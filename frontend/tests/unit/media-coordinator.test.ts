import { describe, expect, it } from '@jest/globals';
import { MediaCoordinator, profileThumbPath, type MediaKey, type MediaValue } from '@/lib/media/coordinator';
import { draftBudgetExceeded, isAbandonedDraft, parseDraft, type MomentDraft } from '@/lib/moment-upload-types';

const ACCOUNT = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const key = (resource: string, account = ACCOUNT): MediaKey => ({ account, category: 'moment', resource });

function value(bytes = 100): MediaValue & { released: boolean } {
  const result = { uri: 'data:image/jpeg;base64,x', bytes, released: false, release: () => { result.released = true; } };
  return result;
}

describe('media coordinator', () => {
  it('dedupes concurrent consumers into one authorized load', async () => {
    const coordinator = new MediaCoordinator();
    let loads = 0;
    const load = async () => { loads += 1; return value(); };
    const first = coordinator.acquire(key('room:1'), load);
    const second = coordinator.acquire(key('room:1'), load);
    const [a, b] = await Promise.all([first.promise, second.promise]);
    expect(loads).toBe(1);
    expect(a).toBe(b);
    first.release();
    second.release();
    const third = coordinator.acquire(key('room:1'), load);
    await third.promise;
    expect(loads).toBe(1);
    third.release();
  });

  it('cancels an in-flight load when the last consumer leaves', async () => {
    const coordinator = new MediaCoordinator();
    let aborted = false;
    const handle = coordinator.acquire(key('room:2'), (signal) => new Promise<MediaValue>((_resolve, reject) => {
      signal.addEventListener('abort', () => { aborted = true; reject(new Error('aborted')); });
    }));
    handle.release();
    await expect(handle.promise).rejects.toThrow('aborted');
    expect(aborted).toBe(true);
    expect(coordinator.stats().loading).toBe(0);
  });

  it('evicts least-recently-used unpinned entries beyond category limits', async () => {
    const coordinator = new MediaCoordinator({ profile: { entries: 2, bytes: 250 }, moment: { entries: 2, bytes: 250 }, memory: { entries: 2, bytes: 250 } });
    const values = [value(), value(), value()];
    for (let index = 0; index < 3; index += 1) {
      const handle = coordinator.acquire(key('room:' + index), async () => values[index]);
      await handle.promise;
      handle.release();
    }
    expect(values[0].released).toBe(true);
    expect(values[1].released).toBe(false);
    expect(coordinator.stats('moment').entries).toBe(2);
  });

  it('never evicts a pinned entry', async () => {
    const coordinator = new MediaCoordinator({ profile: { entries: 1, bytes: 10 }, moment: { entries: 1, bytes: 10 }, memory: { entries: 1, bytes: 10 } });
    const pinned = value(100);
    const first = coordinator.acquire(key('room:a'), async () => pinned);
    await first.promise;
    const second = coordinator.acquire(key('room:b'), async () => value(100));
    await second.promise;
    second.release();
    expect(pinned.released).toBe(false);
    first.release();
  });

  it('clearAccount fences in-flight loads and releases cached values', async () => {
    const coordinator = new MediaCoordinator();
    const cached = value();
    const ready = coordinator.acquire(key('room:cached'), async () => cached);
    await ready.promise;
    ready.release();
    let resolveLoad: ((loaded: MediaValue) => void) | undefined;
    const pending = coordinator.acquire(key('room:pending'), () => new Promise<MediaValue>((resolve) => { resolveLoad = resolve; }));
    coordinator.clearAccount(ACCOUNT);
    expect(cached.released).toBe(true);
    const late = value();
    resolveLoad!(late);
    await expect(pending.promise).rejects.toThrow();
    expect(late.released).toBe(true);
    expect(coordinator.stats().entries).toBe(0);
  });

  it('isolates accounts and invalidates by predicate', async () => {
    const coordinator = new MediaCoordinator();
    const mine = value();
    const theirs = value();
    const a = coordinator.acquire(key('room:1'), async () => mine);
    const b = coordinator.acquire(key('room:1', OTHER), async () => theirs);
    await Promise.all([a.promise, b.promise]);
    a.release();
    b.release();
    coordinator.invalidate((candidate) => candidate.account === ACCOUNT);
    expect(mine.released).toBe(true);
    expect(theirs.released).toBe(false);
  });

  it('does not cache authorization failures', async () => {
    const coordinator = new MediaCoordinator();
    let loads = 0;
    const load = async () => { loads += 1; throw new Error('denied'); };
    await expect(coordinator.acquire(key('room:denied'), load).promise).rejects.toThrow('denied');
    await expect(coordinator.acquire(key('room:denied'), load).promise).rejects.toThrow('denied');
    expect(loads).toBe(2);
    expect(coordinator.stats().entries).toBe(0);
  });

  it('derives the thumbnail path bound to the photo revision', () => {
    expect(profileThumbPath('uid/abc.jpg')).toBe('uid/abc.thumb.jpg');
  });
});

const draft = (patch: Partial<MomentDraft> = {}): MomentDraft => ({
  id: '33333333-3333-4333-8333-333333333333', uid: ACCOUNT,
  room: '44444444-4444-4444-8444-444444444444', missionId: null, caption: '', consent: true,
  createdAt: 1_000_000, width: 100, height: 100, prepared: true, byteLength: 1000,
  state: 'READY', attempts: 0, ...patch,
});

describe('moment draft manifest', () => {
  it('accepts a valid manifest and rejects corrupted or foreign records', () => {
    expect(parseDraft(draft(), ACCOUNT, draft().room)?.id).toBe(draft().id);
    expect(parseDraft({ ...draft(), id: '../../etc/passwd' }, ACCOUNT, draft().room)).toBeUndefined();
    expect(parseDraft(draft(), OTHER, draft().room)).toBeUndefined();
    expect(parseDraft('not an object', ACCOUNT, draft().room)).toBeUndefined();
    expect(parseDraft({ ...draft(), byteLength: 99_000_000 }, ACCOUNT, draft().room)).toBeUndefined();
  });

  it('enforces draft count and aggregate budgets', () => {
    expect(draftBudgetExceeded([draft(), draft(), draft(), draft(), draft()], 1)).toBe(true);
    expect(draftBudgetExceeded([draft({ byteLength: 149 * 1024 * 1024 })], 2 * 1024 * 1024)).toBe(true);
    expect(draftBudgetExceeded([draft()], 1000)).toBe(false);
  });

  it('only abandons never-attempted drafts past retention', () => {
    const now = 1_000_000 + 8 * 24 * 60 * 60 * 1000;
    expect(isAbandonedDraft(draft(), now)).toBe(true);
    expect(isAbandonedDraft(draft({ attempts: 1 }), now)).toBe(false);
    expect(isAbandonedDraft(draft(), 1_000_000 + 1000)).toBe(false);
  });
});
