// Server-side helpers. No HTTP listener, privileged credential or product action.
export type ErrorCode = 'UNAUTHENTICATED' | 'RESOURCE_NOT_FOUND' | 'VALIDATION_FAILED' |
  'IDEMPOTENCY_KEY_CONFLICT' | 'INVALID_STATE' | 'PROVIDER_UNAVAILABLE' | 'INTERNAL';
export type Envelope<T> = { data: T } | { error: { code: ErrorCode; message: string } };
const messages: Record<ErrorCode, string> = {
  UNAUTHENTICATED: 'Authentication required',
  RESOURCE_NOT_FOUND: 'Resource not found',
  VALIDATION_FAILED: 'Invalid request',
  IDEMPOTENCY_KEY_CONFLICT: 'Idempotency key conflict',
  INVALID_STATE: 'Invalid state',
  PROVIDER_UNAVAILABLE: 'Service unavailable',
  INTERNAL: 'Internal error',
};
export function failure(code: ErrorCode): Envelope<never> {
  const safe = Object.hasOwn(messages, code) ? code : 'INTERNAL';
  return { error: { code: safe, message: messages[safe] } };
}
export function uuid(value: unknown): string {
  if (typeof value !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value)) {
    throw new Error('VALIDATION_FAILED');
  }
  return value.toLowerCase();
}
export type VerifiedIdentity = { id: string; role: 'authenticated'; isAnonymous: false };
export type VerifyBearer = (token: string) => Promise<VerifiedIdentity | null>;
// The injected verifier must validate signature, issuer, expiration and role
// (e.g. hosted Auth getUser); decoding unverified JWT is not a verifier.
export async function actor(authorization: string | null, verify: VerifyBearer): Promise<VerifiedIdentity> {
  const match = authorization?.match(/^Bearer ([A-Za-z0-9._-]+)$/);
  if (!match || match[1].length > 8192) throw new Error('UNAUTHENTICATED');
  let identity: VerifiedIdentity | null;
  try { identity = await verify(match[1]); } catch { throw new Error('PROVIDER_UNAVAILABLE'); }
  if (!identity || identity.role !== 'authenticated' || identity.isAnonymous !== false) throw new Error('UNAUTHENTICATED');
  try { return { id: uuid(identity.id), role: 'authenticated', isAnonymous: false }; }
  catch { throw new Error('UNAUTHENTICATED'); }
}
// RTD-02: typed payloads only. Reject floating numbers and ambiguous keys.
type Canonical = null | boolean | string | number | Canonical[] | { [key: string]: Canonical };
export function canonical(value: Canonical): string {
  if (value === null || typeof value === 'boolean') return JSON.stringify(value);
  if (typeof value === 'string') return JSON.stringify(value.normalize('NFC'));
  if (typeof value === 'number' && Number.isSafeInteger(value)) return JSON.stringify(value);
  if (Array.isArray(value)) return '[' + value.map(canonical).join(',') + ']';
  if (typeof value === 'object' && (Object.getPrototypeOf(value) === Object.prototype || Object.getPrototypeOf(value) === null)) {
    const entries = Object.entries(value).map(([key, item]) => [key.normalize('NFC'), item] as const);
    entries.sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0);
    if (new Set(entries.map(([key]) => key)).size !== entries.length) throw new Error('VALIDATION_FAILED');
    return '{' + entries.map(([key, item]) => JSON.stringify(key) + ':' + canonical(item)).join(',') + '}';
  }
  throw new Error('VALIDATION_FAILED');
}
// Worker is deliberately an interface only: no queue/provider/lease policy.
export interface OutboxIntent {
  readonly id: string;
  readonly aggregateId: string;
  readonly recipientEpoch: bigint;
}
export interface WorkerPort {
  claim(): Promise<{ intent: OutboxIntent; fence: string } | null>;
  reauthorize(intent: OutboxIntent, fence: string): Promise<boolean>;
  commitResult(intent: OutboxIntent, fence: string, result: 'accepted' | 'unknown' | 'rejected'): Promise<boolean>;
  ackAfterCommit(intent: OutboxIntent, fence: string): Promise<void>;
}
// No arbitrary data or caller-provided strings reach the log sink.
export function safeLog(event: 'request_completed' | 'request_failed', status: number): string {
  return JSON.stringify({
    event: event === 'request_completed' ? 'request_completed' : 'request_failed',
    status: Number.isInteger(status) && status >= 100 && status <= 599 ? status : 500,
  });
}
