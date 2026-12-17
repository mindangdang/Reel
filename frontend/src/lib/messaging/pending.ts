import { z } from 'zod';

/**
 * Shared pending-message model for group and private chat (V17.4 Phase 2).
 * One stable client UUID per submitted message; retries reuse it so the
 * server idempotency contracts (migration 175) can dedupe. Reconciliation
 * is by server id / client id only, never by text or timestamp.
 */

const pendingState = z.enum(['QUEUED', 'SENDING', 'FAILED', 'REJECTED']);

const pendingMessageSchema = z.object({
  owner: z.string().uuid(),
  kind: z.enum(['group', 'private']),
  conversationId: z.string().uuid(),
  clientId: z.string().uuid(),
  text: z.string().min(1).max(1500),
  replyId: z.string().uuid().optional(),
  promptId: z.string().uuid().optional(),
  createdAt: z.number().int().positive(),
  state: pendingState,
  attempts: z.number().int().min(0).max(99),
  nextRetryAt: z.number().int().positive().optional(),
  error: z.string().max(300).optional(),
});
export type PendingMessage = z.infer<typeof pendingMessageSchema>;

export type MessageAck = {
  id: string;
  clientId?: string | null;
  createdAt?: string;
  duplicate?: boolean;
};

export const OUTBOX_LIMITS = {
  maxPendingPerAccount: 50,
  retentionMs: 24 * 60 * 60 * 1000,
  maxAutoRetries: 5,
  baseBackoffMs: 2000,
  maxBackoffMs: 60_000,
} as const;

export function backoffMs(attempts: number): number {
  return Math.min(OUTBOX_LIMITS.maxBackoffMs, OUTBOX_LIMITS.baseBackoffMs * 2 ** Math.max(0, attempts - 1));
}

/** Server business rejections (P0001) are permanent; transport failures retry. */
export function isPermanentSendError(error: unknown): boolean {
  return Boolean(error && typeof error === 'object'
    && (error as { code?: unknown }).code === 'P0001');
}

export function isDue(op: PendingMessage, now: number): boolean {
  if (op.state === 'QUEUED') return true;
  return op.state === 'FAILED' && op.attempts < OUTBOX_LIMITS.maxAutoRetries
    && (op.nextRetryAt ?? 0) <= now;
}

function isExpired(op: PendingMessage, now: number): boolean {
  return now - op.createdAt > OUTBOX_LIMITS.retentionMs;
}

type ServerRef = { id: string; clientId?: string | null };

/**
 * Pending rows already represented by an authoritative server message
 * (matched by client id) are hidden; the rest keep local creation order
 * after the server-ordered history.
 */
export function visiblePending<T extends ServerRef>(server: readonly T[], pending: readonly PendingMessage[]): PendingMessage[] {
  const ackedClientIds = new Set(server.map((message) => message.clientId).filter(Boolean));
  return pending
    .filter((op) => !ackedClientIds.has(op.clientId))
    .slice()
    .sort((a, b) => a.createdAt - b.createdAt || a.clientId.localeCompare(b.clientId));
}

export function parseStoredOps(raw: string | null, owner: string, now: number): PendingMessage[] {
  if (!raw) return [];
  let value: unknown;
  try { value = JSON.parse(raw); } catch { return []; }
  const parsed = z.array(pendingMessageSchema).max(OUTBOX_LIMITS.maxPendingPerAccount).safeParse(value);
  if (!parsed.success) return [];
  return parsed.data
    .filter((op) => op.owner === owner && !isExpired(op, now))
    // A restart during SENDING is ambiguous: reconcile by retrying with the
    // same client identity instead of assuming success or failure.
    .map((op) => op.state === 'SENDING' ? { ...op, state: 'QUEUED' as const } : op);
}
