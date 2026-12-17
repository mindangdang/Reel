import type { KeyValueBackend } from '@/infrastructure/supabase/session-storage';
import {
  OUTBOX_LIMITS, backoffMs, isDue, isPermanentSendError, parseStoredOps,
  type MessageAck, type PendingMessage,
} from './pending';

/**
 * Durable messaging outbox (V17.4 Phase 3). Account-scoped, bounded, and
 * fenced: an operation only ever sends under its original account, and a
 * completion that lands after an account switch is not applied to the new
 * account. Storage is injected (SecureStore chunked on native, bounded
 * same-origin storage on web) so the logic is unit-testable.
 */

export type SendFn = (op: PendingMessage) => Promise<MessageAck>;

export class OutboxFullError extends Error {
  constructor() { super('보내지 못한 메시지가 너무 많아요. 연결을 확인한 뒤 다시 시도해 주세요.'); }
}

export class OutboxStore {
  private ops = new Map<string, PendingMessage[]>();
  private loaded = new Set<string>();
  private listeners = new Set<() => void>();
  private inFlight = new Set<string>();

  constructor(
    private storage: KeyValueBackend,
    private isCurrentAccount: (uid: string) => boolean,
    private now: () => number = Date.now,
  ) {}

  private key(owner: string) { return `reel.outbox.v1.${owner}`; }

  subscribe(listener: () => void) {
    this.listeners.add(listener);
    return () => { this.listeners.delete(listener); };
  }

  private emit() { this.listeners.forEach((listener) => listener()); }

  async load(owner: string): Promise<PendingMessage[]> {
    if (!this.loaded.has(owner)) {
      const raw = await this.storage.getItem(this.key(owner)).catch(() => null);
      this.ops.set(owner, parseStoredOps(raw, owner, this.now()));
      this.loaded.add(owner);
      this.emit();
    }
    return this.list(owner);
  }

  list(owner: string, kind?: PendingMessage['kind'], conversationId?: string): PendingMessage[] {
    return (this.ops.get(owner) ?? []).filter((op) =>
      (!kind || op.kind === kind) && (!conversationId || op.conversationId === conversationId));
  }

  private async persist(owner: string): Promise<void> {
    const ops = this.ops.get(owner) ?? [];
    if (ops.length === 0) await this.storage.removeItem(this.key(owner));
    else await this.storage.setItem(this.key(owner), JSON.stringify(ops));
  }

  private replace(owner: string, next: PendingMessage[]) {
    this.ops.set(owner, next);
    this.emit();
  }

  /** Persist before any network attempt; failure surfaces, never drops silently. */
  async enqueue(op: PendingMessage): Promise<PendingMessage> {
    await this.load(op.owner);
    const current = this.ops.get(op.owner) ?? [];
    const existing = current.find((item) => item.clientId === op.clientId);
    if (existing) return existing;
    if (current.length >= OUTBOX_LIMITS.maxPendingPerAccount) throw new OutboxFullError();
    this.replace(op.owner, [...current, op]);
    try {
      await this.persist(op.owner);
    } catch (error) {
      this.replace(op.owner, current);
      throw error;
    }
    return op;
  }

  async discard(owner: string, clientId: string): Promise<void> {
    const current = this.ops.get(owner) ?? [];
    const target = current.find((op) => op.clientId === clientId);
    if (!target || target.state === 'SENDING') return;
    this.replace(owner, current.filter((op) => op.clientId !== clientId));
    await this.persist(owner).catch(() => undefined);
  }

  async clearAccount(owner: string): Promise<void> {
    this.ops.delete(owner);
    this.loaded.delete(owner);
    this.emit();
    await this.storage.removeItem(this.key(owner)).catch(() => undefined);
  }

  /**
   * Attempt one operation. Returns the ack on success, null when the op is
   * not due, already in flight, fenced by an account switch, or failed
   * (its persisted state records which).
   */
  async attempt(op: PendingMessage, send: SendFn): Promise<MessageAck | null> {
    if (this.inFlight.has(op.clientId) || !this.isCurrentAccount(op.owner)) return null;
    const current = (this.ops.get(op.owner) ?? []).find((item) => item.clientId === op.clientId);
    if (!current || !isDue(current, this.now())) return null;
    this.inFlight.add(op.clientId);
    const sending = { ...current, state: 'SENDING' as const, error: undefined };
    this.replace(op.owner, (this.ops.get(op.owner) ?? []).map((item) => item.clientId === op.clientId ? sending : item));
    await this.persist(op.owner).catch(() => undefined);
    try {
      const ack = await send(sending);
      if (!this.isCurrentAccount(op.owner)) {
        // Account switched mid-flight: keep the op queued under its own
        // account; the server dedupes by clientId when it later retries.
        this.update(op.owner, op.clientId, { state: 'QUEUED' });
        await this.persist(op.owner).catch(() => undefined);
        return null;
      }
      this.replace(op.owner, (this.ops.get(op.owner) ?? []).filter((item) => item.clientId !== op.clientId));
      await this.persist(op.owner).catch(() => undefined);
      return ack;
    } catch (error) {
      const attempts = sending.attempts + 1;
      const permanent = isPermanentSendError(error);
      this.update(op.owner, op.clientId, permanent
        ? { state: 'REJECTED', attempts, error: errorMessage(error) }
        : { state: 'FAILED', attempts, nextRetryAt: this.now() + backoffMs(attempts), error: errorMessage(error) });
      await this.persist(op.owner).catch(() => undefined);
      return null;
    } finally {
      this.inFlight.delete(op.clientId);
    }
  }

  /** Manual retry: resets the automatic-retry budget, same client identity. */
  async retryNow(op: PendingMessage, send: SendFn): Promise<MessageAck | null> {
    const current = (this.ops.get(op.owner) ?? []).find((item) => item.clientId === op.clientId);
    if (!current || current.state === 'SENDING') return null;
    this.update(op.owner, op.clientId, { state: 'QUEUED', attempts: 0, nextRetryAt: undefined, error: undefined });
    await this.persist(op.owner).catch(() => undefined);
    const queued = (this.ops.get(op.owner) ?? []).find((item) => item.clientId === op.clientId);
    return queued ? this.attempt(queued, send) : null;
  }

  async flushDue(owner: string, send: SendFn): Promise<void> {
    await this.load(owner);
    for (const op of this.list(owner)) {
      if (isDue(op, this.now())) await this.attempt(op, send);
    }
  }

  private update(owner: string, clientId: string, patch: Partial<PendingMessage>) {
    this.replace(owner, (this.ops.get(owner) ?? []).map((item) =>
      item.clientId === clientId ? { ...item, ...patch } : item));
  }
}

function errorMessage(error: unknown): string {
  const message = error instanceof Error ? error.message : '메시지를 보내지 못했어요.';
  return message.slice(0, 300);
}
