import { CryptoDigestAlgorithm, digestStringAsync } from 'expo-crypto';
import * as SecureStore from 'expo-secure-store';
import { chunkedStorage, type KeyValueBackend } from '@/infrastructure/supabase/session-storage';

/**
 * Native outbox storage: pending message content lives in the platform
 * Keychain/Keystore (expo-secure-store), chunked with the same
 * integrity-checked manifest pattern as the session, under its own
 * account-scoped namespace separate from auth credentials.
 */
export const outboxStorage: KeyValueBackend = chunkedStorage({
  getItem: (key) => SecureStore.getItemAsync(key),
  setItem: (key, value) => SecureStore.setItemAsync(key, value),
  removeItem: (key) => SecureStore.deleteItemAsync(key),
}, (value) => digestStringAsync(CryptoDigestAlgorithm.SHA256, value));

export async function clearOutboxAccount(owner: string): Promise<void> {
  await outboxStorage.removeItem(`reel.outbox.v1.${owner}`).catch(() => undefined);
}
