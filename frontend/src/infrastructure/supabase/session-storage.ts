/**
 * Chunked key-value storage for the Supabase session on native.
 *
 * expo-secure-store (Keychain/Keystore) historically rejects values larger
 * than ~2 KB and a Supabase session JSON is larger, so values are split
 * into chunks under a small manifest. The manifest is written last and
 * checks the reconstructed value's length and digest, including
 * updates that keep the same length. Pure logic over an injected backend
 * so it is unit-testable without a device.
 */

export type KeyValueBackend = {
  getItem(key: string): Promise<string | null>;
  setItem(key: string, value: string): Promise<void>;
  removeItem(key: string): Promise<void>;
};

const CHUNK_SIZE = 1800;
const MAX_CHUNKS = 64;

function chunkKey(key: string, index: number): string {
  // SecureStore keys allow alphanumerics plus '.', '-' and '_'.
  return `${key.replace(/[^A-Za-z0-9._-]/g, '_')}.chunk.${index}`;
}

type Manifest = { chunks: number; length: number; digest?: string };

function parseManifest(raw: string | null): Manifest | null {
  if (!raw) return null;
  try {
    const value: unknown = JSON.parse(raw);
    if (!value || typeof value !== 'object') return null;
    const { chunks, length, digest } = value as Record<string, unknown>;
    if (!Number.isInteger(chunks) || !Number.isInteger(length)) return null;
    if ((chunks as number) < 1 || (chunks as number) > MAX_CHUNKS || (length as number) < 0) return null;
    if (digest !== undefined && (typeof digest !== 'string' || !/^[a-f0-9]{64}$/.test(digest))) return null;
    return { chunks: chunks as number, length: length as number, digest };
  } catch {
    return null;
  }
}

export function chunkedStorage(backend: KeyValueBackend, digest: (value: string) => Promise<string>): KeyValueBackend {
  async function removeChunks(key: string, count: number): Promise<void> {
    await Promise.all(Array.from({ length: count }, (_, index) => backend.removeItem(chunkKey(key, index))));
  }
  return {
    async getItem(key) {
      const manifest = parseManifest(await backend.getItem(key));
      if (!manifest) return null;
      const parts = await Promise.all(
        Array.from({ length: manifest.chunks }, (_, index) => backend.getItem(chunkKey(key, index))),
      );
      if (parts.some((part) => part === null)) return null;
      const value = parts.join('');
      if (value.length !== manifest.length || (manifest.digest && await digest(value) !== manifest.digest)) return null;
      return value;
    },
    async setItem(key, value) {
      const previous = parseManifest(await backend.getItem(key));
      const chunks = Math.max(1, Math.ceil(value.length / CHUNK_SIZE));
      if (chunks > MAX_CHUNKS) throw new Error('Session value too large for secure storage');
      const checksum = await digest(value);
      // Keep legacy manifests readable until their first update. Once a
      // write begins, a legacy length check can no longer prove integrity.
      if (previous && !previous.digest) await backend.removeItem(key);
      for (let index = 0; index < chunks; index += 1) {
        await backend.setItem(chunkKey(key, index), value.slice(index * CHUNK_SIZE, (index + 1) * CHUNK_SIZE));
      }
      await backend.setItem(key, JSON.stringify({ chunks, length: value.length, digest: checksum } satisfies Manifest));
      if (previous && previous.chunks > chunks) {
        await Promise.all(Array.from(
          { length: previous.chunks - chunks },
          (_, offset) => backend.removeItem(chunkKey(key, chunks + offset)),
        ));
      }
    },
    async removeItem(key) {
      const manifest = parseManifest(await backend.getItem(key));
      await backend.removeItem(key);
      if (manifest) await removeChunks(key, manifest.chunks);
    },
  };
}

/**
 * One-time migration wrapper: values written by the previous AsyncStorage
 * session persistence are moved into secure storage on first read and the
 * plaintext copy is deleted, so upgrading does not sign the user out or
 * leave a refresh token in AsyncStorage.
 */
export function migratingStorage(secure: KeyValueBackend, legacy: KeyValueBackend): KeyValueBackend {
  return {
    async getItem(key) {
      const current = await secure.getItem(key);
      if (current !== null) return current;
      const previous = await legacy.getItem(key);
      if (previous === null) return null;
      await secure.setItem(key, previous);
      await legacy.removeItem(key);
      return previous;
    },
    async setItem(key, value) {
      // An interrupted new login must not resurrect another account's
      // plaintext session from before the SecureStore upgrade.
      await legacy.removeItem(key);
      await secure.setItem(key, value);
    },
    async removeItem(key) {
      await secure.removeItem(key);
      await legacy.removeItem(key);
    },
  };
}
