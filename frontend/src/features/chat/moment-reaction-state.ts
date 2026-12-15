import type { MomentEmoji, MomentReaction } from '@/lib/types';

type Intent = { revision: number; emoji: MomentEmoji | null };
type State = {
  confirmed: MomentReaction[];
  latest?: Intent;
  inFlightRevision?: number;
  confirmedRevision: number;
  expiresAt: number;
  failed: boolean;
};

export function createMomentReactionState(uid: string, read: () => Promise<MomentReaction[]>, write: (emoji: MomentEmoji | null) => Promise<MomentReaction[]>) {
  let state: State = { confirmed: [], confirmedRevision: 0, expiresAt: 0, failed: false };
  let nextRevision = 0;
  let newestRead = 0;
  let draining = false;
  let disposed = false;
  const listeners = new Set<() => void>();

  function update(part: Partial<State>) {
    if (disposed) return;
    state = { ...state, ...part };
    listeners.forEach((listener) => listener());
  }

  async function drain() {
    if (draining || disposed) return;
    draining = true;
    while (state.latest && !disposed) {
      const intent = state.latest;
      update({ inFlightRevision: intent.revision });
      try {
        const result = await write(intent.emoji);
        update({
          confirmed: result, confirmedRevision: intent.revision, expiresAt: Date.now() + 10_000,
          latest: state.latest?.revision === intent.revision ? undefined : state.latest, failed: false,
        });
      } catch {
        if (state.latest?.revision === intent.revision) update({ latest: undefined, failed: true, expiresAt: 0 });
      }
    }
    draining = false;
    update({ inFlightRevision: undefined });
  }

  return {
    getSnapshot: () => state,
    subscribe(listener: () => void) {
      listeners.add(listener);
      return () => { listeners.delete(listener); };
    },
    seed(confirmed: MomentReaction[]) {
      if (newestRead || nextRevision || state.expiresAt) return;
      update({ confirmed, expiresAt: Date.now() + 10_000 });
    },
    async refresh(force = false) {
      if (disposed || draining || (!force && Date.now() < state.expiresAt)) return;
      const readId = ++newestRead;
      const writeBarrier = nextRevision;
      try {
        const confirmed = await read();
        if (readId !== newestRead || writeBarrier !== nextRevision || draining) return;
        update({ confirmed, expiresAt: Date.now() + 10_000 });
      } catch {
        // The caller can retry on reconnect; do not reauthorize any cached photo.
      }
    },
    choose(emoji: MomentEmoji) {
      if (disposed) return;
      const shown = state.latest ? state.latest.emoji : state.confirmed.find((reaction) => reaction.userId === uid)?.emoji;
      update({ latest: { emoji: shown === emoji ? null : emoji, revision: ++nextRevision }, failed: false });
      void drain();
    },
    dispose() {
      disposed = true;
      listeners.clear();
      state = { confirmed: [], confirmedRevision: 0, expiresAt: 0, failed: false };
    },
  };
}

export function visibleReactions(state: State, uid: string) {
  if (!state.latest) return state.confirmed;
  const withoutMe = state.confirmed.filter((reaction) => reaction.userId !== uid);
  return state.latest.emoji ? [...withoutMe, { userId: uid, name: '나', emoji: state.latest.emoji }] : withoutMe;
}
