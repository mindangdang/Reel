/**
 * Bounded media resource coordinator (V17.4 Phase 4).
 *
 * Privacy-first policy: received private media lives only in this
 * account-scoped in-memory cache. Nothing here persists to disk, signed URL
 * strings are never resource identity, and every loader still goes through
 * the existing authorized read path — the coordinator is never an alternate
 * authorization path. Invalidation (logout, account switch, block, privacy
 * revision, consent withdrawal, photo replacement, deletion) fences
 * in-flight loads so a stale completion cannot resurrect private content.
 */

type MediaCategory = 'profile' | 'moment' | 'memory';

export type MediaValue = {
  uri: string;
  /** Retained encoded bytes, used for the category budget. */
  bytes: number;
  /** Release the underlying resource (object URL revocation on web). */
  release: () => void;
};

export type MediaKey = {
  account: string;
  category: MediaCategory;
  resource: string;
  revision?: string | number;
};

const MEDIA_LIMITS: Record<MediaCategory, { entries: number; bytes: number }> = {
  profile: { entries: 64, bytes: 8 * 1024 * 1024 },
  moment: { entries: 12, bytes: 12 * 1024 * 1024 },
  memory: { entries: 12, bytes: 12 * 1024 * 1024 },
};

type Entry = {
  key: MediaKey;
  consumers: number;
  value?: MediaValue;
  promise?: Promise<MediaValue>;
  abort?: AbortController;
  generation: number;
};

type MediaHandle = {
  promise: Promise<MediaValue>;
  release: () => void;
};

function keyId(key: MediaKey) {
  return [key.account, key.category, key.resource, key.revision ?? ''].join('|');
}

export class MediaCoordinator {
  private entries = new Map<string, Entry>();
  private generations = new Map<string, number>();

  constructor(private limits = MEDIA_LIMITS) {}

  private generation(account: string) {
    return this.generations.get(account) ?? 0;
  }

  /**
   * Acquire a resource. Concurrent consumers share one authorized load;
   * a resolved entry is reused until evicted or invalidated. Releasing the
   * last consumer of an in-flight load cancels it; releasing a resolved
   * entry only unpins it for LRU eviction.
   */
  acquire(key: MediaKey, load: (signal: AbortSignal) => Promise<MediaValue>): MediaHandle {
    const id = keyId(key);
    let entry = this.entries.get(id);
    if (entry?.value) {
      this.touch(id, entry);
      entry.consumers += 1;
      return { promise: Promise.resolve(entry.value), release: () => this.releaseConsumer(id) };
    }
    if (!entry) {
      const created: Entry = { key, consumers: 0, generation: this.generation(key.account) };
      entry = created;
      this.entries.set(id, created);
      const abort = new AbortController();
      created.abort = abort;
      created.promise = load(abort.signal).then((value) => {
        if (this.entries.get(id) !== created || created.generation !== this.generation(key.account)) {
          value.release();
          throw new Error('media load superseded');
        }
        created.value = value;
        created.promise = undefined;
        created.abort = undefined;
        this.touch(id, created);
        this.evict(key.category);
        return value;
      }).catch((error: unknown) => {
        if (this.entries.get(id) === created) this.entries.delete(id);
        throw error;
      });
    }
    entry.consumers += 1;
    const promise = entry.promise!;
    return { promise, release: () => this.releaseConsumer(id) };
  }

  private releaseConsumer(id: string) {
    const entry = this.entries.get(id);
    if (!entry) return;
    entry.consumers = Math.max(0, entry.consumers - 1);
    if (entry.consumers === 0 && entry.promise && entry.abort) {
      // Nobody is waiting on this load any more; cancel instead of letting
      // an unbounded request run after scrolling away.
      this.entries.delete(id);
      entry.abort.abort();
    } else if (entry.consumers === 0) {
      this.evict(entry.key.category);
    }
  }

  private touch(id: string, entry: Entry) {
    this.entries.delete(id);
    this.entries.set(id, entry);
  }

  private evict(category: MediaCategory) {
    const limit = this.limits[category];
    const mine = [...this.entries.entries()].filter(([, entry]) => entry.key.category === category && entry.value);
    let bytes = mine.reduce((sum, [, entry]) => sum + (entry.value?.bytes ?? 0), 0);
    let count = mine.length;
    for (const [id, entry] of mine) {
      if (count <= limit.entries && bytes <= limit.bytes) break;
      if (entry.consumers > 0) continue;
      this.entries.delete(id);
      entry.value?.release();
      bytes -= entry.value?.bytes ?? 0;
      count -= 1;
    }
  }

  /** Drop matching entries and fence their in-flight loads. */
  invalidate(match: (key: MediaKey) => boolean) {
    for (const [id, entry] of [...this.entries]) {
      if (!match(entry.key)) continue;
      this.entries.delete(id);
      entry.abort?.abort();
      entry.value?.release();
    }
  }

  /** Logout / account switch / restriction: nothing of this account remains. */
  clearAccount(account: string) {
    this.generations.set(account, this.generation(account) + 1);
    this.invalidate((key) => key.account === account);
  }

  stats(category?: MediaCategory) {
    const mine = [...this.entries.values()].filter((entry) => !category || entry.key.category === category);
    return {
      entries: mine.filter((entry) => entry.value).length,
      loading: mine.filter((entry) => entry.promise).length,
      bytes: mine.reduce((sum, entry) => sum + (entry.value?.bytes ?? 0), 0),
    };
  }
}

export const mediaCoordinator = new MediaCoordinator();

/** Profile thumbnail object bound to the same photo revision (spec 7.5/7.11). */
export function profileThumbPath(photoPath: string) {
  return photoPath.endsWith('.jpg') ? photoPath.slice(0, -4) + '.thumb.jpg' : photoPath + '.thumb.jpg';
}
