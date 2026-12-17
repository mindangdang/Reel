import { describe, expect, it } from '@jest/globals';
import { OutboxStore, OutboxFullError } from '@/lib/messaging/outbox';
import { visiblePending, type PendingMessage } from '@/lib/messaging/pending';

const OWNER = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const ROOM = '33333333-3333-4333-8333-333333333333';
let seq = 0;
function op(patch: Partial<PendingMessage> = {}): PendingMessage {
  seq += 1;
  return {
    owner: OWNER, kind: 'private', conversationId: ROOM,
    clientId: `44444444-4444-4444-8444-${String(seq).padStart(12, '0')}`,
    text: '안녕', createdAt: 1_000_000 + seq, state: 'QUEUED', attempts: 0, ...patch,
  };
}
function memoryBackend() {
  const map = new Map<string, string>();
  return {
    map,
    getItem: async (key: string) => map.get(key) ?? null,
    setItem: async (key: string, value: string) => { map.set(key, value); },
    removeItem: async (key: string) => { map.delete(key); },
  };
}
const ack = (o: PendingMessage) => ({ id: '55555555-5555-4555-8555-555555555555', clientId: o.clientId });

describe('messaging outbox', () => {
  it('persists before sending and removes the op on ack', async () => {
    const backend = memoryBackend();
    const store = new OutboxStore(backend, () => true, () => 2_000_000);
    const item = op();
    await store.enqueue(item);
    expect(backend.map.size).toBe(1);
    const result = await store.attempt(item, async (o) => ack(o));
    expect(result?.clientId).toBe(item.clientId);
    expect(store.list(OWNER)).toEqual([]);
    expect(backend.map.size).toBe(0);
  });

  it('survives restart: SENDING reloads as QUEUED with the same client id', async () => {
    const backend = memoryBackend();
    const first = new OutboxStore(backend, () => true, () => 2_000_000);
    const item = op({ state: 'SENDING' });
    await first.enqueue(item);
    const restarted = new OutboxStore(backend, () => true, () => 2_000_100);
    const loaded = await restarted.load(OWNER);
    expect(loaded).toHaveLength(1);
    expect(loaded[0]).toMatchObject({ clientId: item.clientId, state: 'QUEUED' });
  });

  it('lost ack: retry reuses the same client identity', async () => {
    const store = new OutboxStore(memoryBackend(), () => true, () => 2_000_000);
    const item = op();
    await store.enqueue(item);
    const seen: string[] = [];
    await store.attempt(item, async (o) => { seen.push(o.clientId); throw new Error('timeout'); });
    expect(store.list(OWNER)[0]).toMatchObject({ state: 'FAILED', attempts: 1 });
    const result = await store.retryNow(item, async (o) => { seen.push(o.clientId); return ack(o); });
    expect(seen).toEqual([item.clientId, item.clientId]);
    expect(result?.id).toBeTruthy();
    expect(store.list(OWNER)).toEqual([]);
  });

  it('permanent server rejection is not auto-retried', async () => {
    const store = new OutboxStore(memoryBackend(), () => true, () => 2_000_000);
    const item = op();
    await store.enqueue(item);
    const rejection = Object.assign(new Error('차단된 상대예요.'), { code: 'P0001' });
    await store.attempt(item, async () => { throw rejection; });
    expect(store.list(OWNER)[0]).toMatchObject({ state: 'REJECTED', error: '차단된 상대예요.' });
    let calls = 0;
    await store.flushDue(OWNER, async (o) => { calls += 1; return ack(o); });
    expect(calls).toBe(0);
  });

  it('account switch mid-send fences the completion', async () => {
    let current = OWNER;
    const store = new OutboxStore(memoryBackend(), (uid) => uid === current, () => 2_000_000);
    const item = op();
    await store.enqueue(item);
    const result = await store.attempt(item, async (o) => { current = OTHER; return ack(o); });
    expect(result).toBeNull();
    expect(store.list(OWNER)[0]).toMatchObject({ state: 'QUEUED' });
    expect(store.list(OTHER)).toEqual([]);
  });

  it('storage write failure surfaces and keeps no phantom op', async () => {
    const backend = memoryBackend();
    backend.setItem = async () => { throw new Error('disk full'); };
    const store = new OutboxStore(backend, () => true, () => 2_000_000);
    await expect(store.enqueue(op())).rejects.toThrow('disk full');
    expect(store.list(OWNER)).toEqual([]);
  });

  it('corrupted stored data loads as empty, expired ops are dropped', async () => {
    const backend = memoryBackend();
    backend.map.set(`reel.outbox.v1.${OWNER}`, '{broken');
    const store = new OutboxStore(backend, () => true, () => 2_000_000);
    expect(await store.load(OWNER)).toEqual([]);
    const old = op({ createdAt: 1 });
    backend.map.set(`reel.outbox.v1.${OWNER}`, JSON.stringify([old]));
    const fresh = new OutboxStore(backend, () => true, () => 1 + 25 * 60 * 60 * 1000);
    expect(await fresh.load(OWNER)).toEqual([]);
  });

  it('enforces the 50-op limit without silent deletion', async () => {
    const store = new OutboxStore(memoryBackend(), () => true, () => 2_000_000);
    for (let i = 0; i < 50; i += 1) await store.enqueue(op());
    await expect(store.enqueue(op())).rejects.toBeInstanceOf(OutboxFullError);
    expect(store.list(OWNER)).toHaveLength(50);
  });

  it('visiblePending hides acked rows by client id, never by text', () => {
    const mine = op({ text: '같은 말' });
    const other = op({ text: '같은 말' });
    const server = [{ id: 'a', clientId: mine.clientId }];
    expect(visiblePending(server, [mine, other])).toEqual([other]);
  });
});
