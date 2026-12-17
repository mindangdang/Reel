/**
 * Pure push delivery logic for push-dispatch (V17.3 Workstream C).
 * Kept dependency-free and erasable-syntax-only so it runs under Deno in
 * production and under `node --test` locally. Payload contract mirrors
 * frontend/src/lib/push-contract.ts (v1); the Swift extension validates the
 * same shape a third time. Bump all three together.
 *
 * Delivery semantics: at-least-once with duplicate suppression where the
 * provider supports it (dedupe keys, collapseId). No exactly-once claim:
 * Expo tickets only prove Expo accepted the message, receipts only prove
 * APNs/FCM accepted it — neither proves the device displayed it.
 */

export type ReelComm = {
  v: 1;
  kind: 'direct_message' | 'group_message' | 'moment_reply';
  eventId: string;
  messageId: string;
  sender: { id: string; name: string; avatarPath?: string; avatarUrl?: string; avatarExpiresAt?: string };
  conversation: {
    id: string;
    type: 'direct' | 'group';
    groupName?: string;
    others?: { id: string; name: string }[];
  };
  preview?: string;
  path: string;
};

export type PushData = {
  v: 1;
  eventId: string;
  accountId?: string;
  kind?: string;
  path?: string;
  conversationId?: string;
  reelComm?: ReelComm;
};

export type ClaimedMessage = {
  to: string;
  title: string;
  body: string;
  data: PushData;
};

export type ExpoMessage = ClaimedMessage & {
  sound: 'default';
  badge?: number;
  channelId: string;
  priority: 'high' | 'normal';
  ttl: number;
  mutableContent?: boolean;
  categoryId?: string;
  collapseId?: string;
  threadId?: string;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const COMM_KINDS = new Set(['direct_message', 'group_message', 'moment_reply']);

/** Server-side mirror of the client contract validation. */
export function validateReelComm(value: unknown): ReelComm | null {
  if (!value || typeof value !== 'object') return null;
  const comm = value as ReelComm;
  if (comm.v !== 1 || !COMM_KINDS.has(comm.kind)) return null;
  if (!UUID.test(comm.eventId ?? '') || !UUID.test(comm.messageId ?? '')) return null;
  const sender = comm.sender;
  if (!sender || !UUID.test(sender.id ?? '') || !sender.name || sender.name.length > 40) return null;
  const conversation = comm.conversation;
  if (!conversation || !UUID.test(conversation.id ?? '')) return null;
  if (comm.kind === 'direct_message' && conversation.type !== 'direct') return null;
  if (comm.kind !== 'direct_message' && conversation.type !== 'group') return null;
  if (conversation.others && (conversation.others.length > 8
    || conversation.others.some((other) => !UUID.test(other.id ?? '') || other.id === sender.id
      || !other.name || other.name.length > 40))) return null;
  if (conversation.groupName && conversation.groupName.length > 60) return null;
  if (comm.preview && comm.preview.length > 160) return null;
  if (!comm.path?.startsWith('/') || comm.path.length > 200) return null;
  return comm;
}

/** Ordinary-event classification for legacy inbox notices by destination. */
export function ordinaryKindForPath(path: string | undefined): string {
  if (!path) return 'system';
  if (path.startsWith('/deposit/')) return 'deposit';
  if (path.startsWith('/checkin/')) return 'checkin';
  if (path.startsWith('/meeting')) return 'appointment';
  if (path.startsWith('/group-activity/') || path.startsWith('/my-group?activity=')) return 'appointment';
  if (path.startsWith('/socialing')) return 'matching';
  if (path.startsWith('/friend-') || path === '/groups') return 'invite';
  return 'system';
}

const MAX_PAYLOAD_BYTES = 3800; // APNs/FCM cap is 4096; keep headroom.

function byteLength(value: unknown): number {
  return new TextEncoder().encode(JSON.stringify(value)).length;
}

/**
 * Build the Expo Push message. Communication payloads get mutableContent so
 * iOS runs the Notification Service Extension; everything else stays an
 * ordinary notification. Oversized payloads degrade stepwise (drop preview,
 * then avatar, then the whole comm block) instead of failing MessageTooBig.
 */
export function buildExpoMessage(message: ClaimedMessage, badge: number | undefined): ExpoMessage {
  const data: PushData = { ...message.data };
  let comm = data.reelComm ? validateReelComm(data.reelComm) : null;
  if (comm && data.kind && data.kind !== comm.kind) comm = null;
  if (comm) {
    data.reelComm = comm;
    // Guard-rechecked group messages arrive without the claim envelope;
    // derive it from the validated comm block instead of dropping comm.
    data.v = 1;
    data.kind = comm.kind;
    data.eventId = data.eventId ?? comm.eventId;
  } else delete data.reelComm;
  if (!comm && !data.kind) data.kind = ordinaryKindForPath(data.path);

  const build = (): ExpoMessage => ({
    to: message.to,
    title: message.title,
    body: message.body,
    data,
    sound: 'default',
    ...(badge !== undefined ? { badge } : {}),
    channelId: comm ? 'messages' : 'default',
    priority: 'high',
    ttl: comm ? 3600 : 86400,
    ...(comm ? {
      mutableContent: true,
      categoryId: 'reel_message',
      collapseId: `conv-${comm.conversation.id}`,
      threadId: `conv-${comm.conversation.id}`,
    } : {
      collapseId: `event-${data.eventId}`,
      threadId: data.path?.startsWith('/group/') ? `conv-${data.path.slice(7)}` : 'reel',
    }),
  });

  let built = build();
  if (byteLength(built) <= MAX_PAYLOAD_BYTES) return built;
  if (comm?.preview) { delete comm.preview; built = build(); }
  if (byteLength(built) <= MAX_PAYLOAD_BYTES) return built;
  if (comm?.sender.avatarUrl) {
    delete comm.sender.avatarUrl;
    delete comm.sender.avatarExpiresAt;
    built = build();
  }
  if (byteLength(built) <= MAX_PAYLOAD_BYTES) return built;
  delete data.reelComm;
  comm = null;
  return build();
}

export type TicketOutcome =
  | { state: 'ticketed'; ticketId: string }
  | { state: 'invalid_token'; error: string }
  | { state: 'retry'; error: string }
  | { state: 'failed'; error: string };

export function classifyTicket(ticket: { status?: string; id?: string; details?: { error?: string } } | undefined): TicketOutcome {
  if (!ticket) return { state: 'retry', error: 'ticket_missing' };
  if (ticket.status === 'ok' && ticket.id) return { state: 'ticketed', ticketId: ticket.id };
  const error = ticket.details?.error ?? 'ticket_error';
  if (error === 'DeviceNotRegistered') return { state: 'invalid_token', error };
  if (error === 'MessageTooBig') return { state: 'failed', error };
  return { state: 'retry', error };
}

export type ReceiptOutcome =
  | { state: 'receipt_ok' }
  | { state: 'invalid_token'; error: string }
  | { state: 'retry'; error: string }
  | { state: 'failed'; error: string }
  | { state: 'config_error'; error: string };

export function classifyReceipt(receipt: { status?: string; details?: { error?: string } } | undefined): ReceiptOutcome | null {
  if (!receipt) return null; // not available yet; caller keeps waiting until expiry
  if (receipt.status === 'ok') return { state: 'receipt_ok' };
  const error = receipt.details?.error ?? 'receipt_error';
  if (error === 'DeviceNotRegistered') return { state: 'invalid_token', error };
  if (error === 'MessageRateExceeded') return { state: 'retry', error };
  if (error === 'InvalidCredentials' || error === 'MismatchSenderId') return { state: 'config_error', error };
  return { state: 'failed', error };
}

/** Bounded exponential backoff with deterministic jitter from the delivery id. */
export function retryDelaySeconds(attempt: number, seed: string): number {
  const base = Math.min(30 * 2 ** Math.max(0, attempt - 1), 3600);
  let hash = 0;
  for (const char of seed) hash = (hash * 31 + char.charCodeAt(0)) >>> 0;
  return base + (hash % 30);
}

export const MAX_DELIVERY_ATTEMPTS = 5;
export const RECEIPT_CHECK_AFTER_SECONDS = 15 * 60; // Expo guidance
export const RECEIPT_EXPIRES_AFTER_SECONDS = 24 * 3600; // Expo clears receipts

export function chunk<T>(items: T[], size: number): T[][] {
  const batches: T[][] = [];
  for (let start = 0; start < items.length; start += size) batches.push(items.slice(start, start + size));
  return batches;
}
