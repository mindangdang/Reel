import { expect, jest, test } from '@jest/globals';
import { createMomentReactionState, visibleReactions } from '@/features/chat/moment-reaction-state';
import type { MomentEmoji, MomentReaction } from '@/lib/types';

const reaction = (emoji: MomentEmoji, userId = 'me'): MomentReaction => ({ userId, name: userId, emoji });
function deferred<T>() {
  let resolve!: (value: T) => void;
  let reject!: (reason?: unknown) => void;
  const promise = new Promise<T>((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
}
const results = (store: ReturnType<typeof createMomentReactionState>) => visibleReactions(store.getSnapshot(), 'me').map((item) => item.emoji);

// Seazon RoomMomentReactionStateRegression.swift, shared views and in-flight queries.
test('a selection immediately appears in two views and an earlier query cannot overwrite it', async () => {
  const old = deferred<MomentReaction[]>();
  const write = deferred<MomentReaction[]>();
  const store = createMomentReactionState('me', () => old.promise, () => write.promise);
  const card = jest.fn(() => results(store));
  const viewer = jest.fn(() => results(store));
  const releaseCard = store.subscribe(card);
  const releaseViewer = store.subscribe(viewer);
  const reading = store.refresh();
  store.choose('❤️');
  expect(card).toHaveLastReturnedWith(['❤️']);
  expect(viewer).toHaveLastReturnedWith(['❤️']);
  write.resolve([reaction('❤️')]);
  await write.promise;
  old.resolve([reaction('👍')]);
  await reading;
  expect(results(store)).toEqual(['❤️']);
  releaseCard();
  releaseViewer();
});

// Seazon removal and consecutive failures, using the last server-confirmed value.
test('a failed removal restores the confirmed reaction and a successful removal can be cached empty', async () => {
  const write = jest.fn<(emoji: MomentEmoji | null) => Promise<MomentReaction[]>>()
    .mockRejectedValueOnce(new Error('offline'))
    .mockResolvedValueOnce([]);
  const read = jest.fn<() => Promise<MomentReaction[]>>().mockResolvedValue([]);
  const store = createMomentReactionState('me', read, write);
  store.seed([reaction('❤️')]);
  store.choose('❤️');
  expect(results(store)).toEqual([]);
  await Promise.resolve();
  expect(results(store)).toEqual(['❤️']);
  store.choose('❤️');
  await Promise.resolve();
  expect(write.mock.calls).toEqual([[null], [null]]);
  expect(results(store)).toEqual([]);
  await store.refresh();
  expect(read).not.toHaveBeenCalled();
  expect(store.getSnapshot().failed).toBe(false);
});

test('two failed writes roll back to the last confirmed value, with only one request in flight', async () => {
  const older = deferred<MomentReaction[]>();
  const newer = deferred<MomentReaction[]>();
  const write = jest.fn<(emoji: MomentEmoji | null) => Promise<MomentReaction[]>>()
    .mockImplementationOnce(() => older.promise)
    .mockImplementationOnce(() => newer.promise);
  const store = createMomentReactionState('me', async () => [], write);
  store.seed([reaction('🙌')]);
  store.choose('❤️');
  store.choose('😊');
  expect(write.mock.calls).toEqual([['❤️']]);
  expect(results(store)).toEqual(['😊']);
  older.reject();
  await Promise.resolve();
  expect(write.mock.calls).toEqual([['❤️'], ['😊']]);
  expect(results(store)).toEqual(['😊']);
  newer.reject();
  await Promise.resolve();
  expect(results(store)).toEqual(['🙌']);
  expect(store.getSnapshot().failed).toBe(true);
});

test('an earlier success cannot replace a newer local choice or a newer confirmed choice', async () => {
  const earlier = deferred<MomentReaction[]>();
  const later = deferred<MomentReaction[]>();
  const write = jest.fn<(emoji: MomentEmoji | null) => Promise<MomentReaction[]>>()
    .mockImplementationOnce(() => earlier.promise)
    .mockImplementationOnce(() => later.promise);
  const store = createMomentReactionState('me', async () => [], write);
  store.choose('❤️');
  store.choose('😊');
  earlier.resolve([reaction('❤️')]);
  await earlier.promise;
  expect(results(store)).toEqual(['😊']);
  later.resolve([reaction('😊')]);
  await later.promise;
  expect(store.getSnapshot().confirmedRevision).toBe(2);
  expect(results(store)).toEqual(['😊']);
});

// Instances are scoped to a moment, room, viewer, and current privacy epoch.
test('disposing one scope for logout, block or deletion cannot carry data or a pending result into another', async () => {
  const pending = deferred<MomentReaction[]>();
  const first = createMomentReactionState('me', async () => [], () => pending.promise);
  const second = createMomentReactionState('me', async () => [], async () => []);
  const otherAccount = createMomentReactionState('other', async () => [], async () => []);
  first.seed([reaction('❤️')]);
  second.seed([reaction('👍')]);
  first.choose('😊');
  first.dispose();
  pending.resolve([reaction('😊')]);
  await pending.promise;
  expect(results(first)).toEqual([]);
  expect(results(second)).toEqual(['👍']);
  expect(results(otherAccount)).toEqual([]);
});
