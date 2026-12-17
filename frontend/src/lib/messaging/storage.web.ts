import type { KeyValueBackend } from '@/infrastructure/supabase/session-storage';

/**
 * Web outbox storage: bounded same-origin localStorage, account-scoped keys,
 * no auth tokens stored alongside message content. Browser storage is not
 * encrypted; the outbox limits (50 ops / 24 h) bound exposure, and explicit
 * logout clears the account namespace.
 */
export const outboxStorage: KeyValueBackend = {
  getItem: async (key) => { try { return window.localStorage.getItem(key); } catch { return null; } },
  setItem: async (key, value) => { window.localStorage.setItem(key, value); },
  removeItem: async (key) => { try { window.localStorage.removeItem(key); } catch { /* already gone */ } },
};

export async function clearOutboxAccount(owner: string): Promise<void> {
  await outboxStorage.removeItem(`reel.outbox.v1.${owner}`).catch(() => undefined);
}
