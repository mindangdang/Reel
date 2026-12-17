import { randomUUID } from 'expo-crypto';
import {
  launchCameraAsync, launchImageLibraryAsync, requestCameraPermissionsAsync, type ImagePickerOptions,
} from 'expo-image-picker';
import { useEffect, useEffectEvent, useRef, useState } from 'react';
import { AppState, Platform } from 'react-native';
import { useApp } from '@/lib/api';
import { renderJpeg } from '@/lib/image-jpeg';
import { localImage, recoverDraft, removeDraft, saveDraft, saveOptimized, saveOriginal, sweepDrafts } from '@/lib/moment-storage';
import { maxPhotoBytes, type LocalImage, type MomentDraft, type MomentUploadState } from '@/lib/moment-upload-types';
import { momentStatus, postMoment, refreshMomentRoom, removeMoment } from './moment-api';

const photoOnly: ImagePickerOptions = { mediaTypes: ['images'], exif: false, quality: 1, allowsMultipleSelection: false };

async function prepare(draft: MomentDraft) {
  const source = await localImage(draft);
  try {
    const saved = await renderJpeg({ uri: source.uri, width: draft.width, height: draft.height },
      { maxDimension: 1100, compress: 0.72 });
    return await saveOptimized(draft, saved.uri, maxPhotoBytes);
  } finally {
    source.release();
  }
}

export function useMomentDraft(uid: string | null, room: string, enabled: boolean, onPublished: (messageId?: string) => void) {
  const [draft, setDraft] = useState<MomentDraft>();
  const [ready, setReady] = useState(false);
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState(0);
  const [error, setError] = useState<string>();
  const [localPreview, setLocalPreview] = useState<{ id: string; uri: string }>();
  const active = useRef(false);
  const inFlight = useRef<AbortController | null>(null);
  const live = useRef<MomentDraft | undefined>(undefined);
  const safe = () => active.current && useApp.getState().uid === uid;

  function update(next: MomentDraft | undefined) {
    live.current = next;
    if (safe()) setDraft(next);
  }

  async function persist(next: MomentDraft, state: MomentUploadState) {
    const changed = { ...next, state };
    await saveDraft(changed);
    update(changed);
    return changed;
  }

  async function finish(job: MomentDraft, messageId: string | null) {
    // A crash after this write still reconciles the same published ID on launch.
    await persist(job, 'PUBLISHED');
    await removeDraft(job);
    update(undefined);
    if (safe()) onPublished(messageId ?? undefined);
    refreshMomentRoom(job.uid, job.room);
  }

  async function verify(job: MomentDraft) {
    await persist(job, 'VERIFYING');
    const status = await momentStatus(job);
    if (status.state === 'PUBLISHED') {
      await finish(job, status.messageId);
      return undefined;
    }
    if (status.state === 'DELETED') {
      await removeDraft(job);
      update(undefined);
      if (safe()) setError('삭제된 사진이에요.');
      return undefined;
    }
    return status.state;
  }

  async function run(operation: (signal: AbortSignal) => Promise<void>) {
    if (!safe() || inFlight.current) return;
    const gate = new AbortController();
    inFlight.current = gate;
    setBusy(true);
    setError(undefined);
    try {
      await operation(gate.signal);
    } catch (failure) {
      if (safe() && !gate.signal.aborted) {
        const job = live.current;
        if (job && job.state !== 'PUBLISHED') await persist(job, 'FAILED').catch(() => undefined);
        setError(failure instanceof Error ? failure.message : '사진 요청을 완료하지 못했어요.');
      }
    } finally {
      if (inFlight.current === gate) {
        inFlight.current = null;
        if (safe()) setBusy(false);
      }
    }
  }

  function check() {
    return run(async () => {
      const job = live.current;
      if (!job || job.attempts === 0) return;
      const status = await verify(job);
      if (status) await persist(job, 'FAILED');
    });
  }

  const checkRecovered = useEffectEvent(check);
  useEffect(() => {
    if (!uid || !enabled) return;
    active.current = true;
    let alive = true;
    void sweepDrafts(uid).catch(() => undefined);
    void recoverDraft(uid, room).then((recovery) => {
      if (!alive || useApp.getState().uid !== uid) return;
      let loaded = recovery?.draft;
      if (loaded && recovery && !recovery.preparedExists && recovery.originalExists && loaded.prepared) {
        // Prepared file lost (interrupted write/cleanup): regenerate from the
        // original under the same draft identity instead of a new publication.
        loaded = { ...loaded, prepared: false, byteLength: undefined, state: 'FAILED' };
        void saveDraft(loaded).catch(() => undefined);
        setError('준비한 사진이 없어 원본에서 다시 준비할 수 있어요.');
      } else if (loaded && recovery && !recovery.originalExists && !recovery.preparedExists && !loaded.attempts) {
        setError('기기에 저장한 사진을 찾을 수 없어요. 초안을 버리고 다시 선택해 주세요.');
      }
      live.current = loaded;
      setDraft(loaded);
      if (loaded?.attempts) void checkRecovered();
    }).catch(() => { if (alive) setError('기기에 저장한 사진을 읽지 못했어요.'); })
      .finally(() => { if (alive) setReady(true); });
    const subscription = AppState.addEventListener('change', (state) => {
      if (state === 'active' && live.current?.attempts) void checkRecovered();
    });
    return () => {
      alive = false;
      active.current = false;
      inFlight.current?.abort();
      subscription.remove();
    };
  }, [uid, room, enabled]);

  const jobId = draft?.id;
  const prepared = draft?.prepared;
  const preview = enabled && localPreview?.id === jobId ? localPreview?.uri : undefined;
  useEffect(() => {
    const current = live.current;
    if (!enabled || !current || current.id !== jobId || current.prepared !== prepared || !prepared) return;
    let released = false;
    let image: LocalImage | undefined;
    void localImage(current).then((value) => {
      if (released) { value.release(); return; }
      image = value;
      setLocalPreview({ id: current.id, uri: value.uri });
    }).catch(() => { if (!released) setError('미리보기 사진을 불러오지 못했어요.'); });
    return () => { released = true; image?.release(); };
  }, [enabled, jobId, prepared]);

  function pick(from: 'camera' | 'library', missionId: string | null, caption: string) {
    return run(async () => {
      if (!uid || live.current) return;
      if (from === 'camera' && !(await requestCameraPermissionsAsync()).granted) {
        throw new Error('카메라 권한을 허용하거나 앨범에서 사진을 골라 주세요.');
      }
      const result = await (from === 'camera' ? launchCameraAsync(photoOnly) : launchImageLibraryAsync(photoOnly));
      if (result.canceled) return;
      const asset = result.assets[0];
      try {
        if (!safe()) return;
        if (!asset || asset.width < 1 || asset.height < 1) throw new Error('선택한 사진을 열 수 없어요.');
        if (asset.fileSize && asset.fileSize > 30_000_000) throw new Error('30MB 이하의 사진을 선택해 주세요.');
        const job: MomentDraft = {
          id: randomUUID(), uid, room, missionId, caption, consent: false, createdAt: Date.now(),
          width: asset.width, height: asset.height, attempts: 0, prepared: false, state: 'PREPARING',
        };
        await saveOriginal(job, asset.uri);
        update(job);
        update(await prepare(job));
      } finally {
        if (Platform.OS === 'web' && asset?.uri.startsWith('blob:')) URL.revokeObjectURL(asset.uri);
      }
    });
  }

  function retryPreparation() {
    return run(async () => {
      const job = live.current;
      if (!job || job.prepared) return;
      update(await prepare(await persist(job, 'PREPARING')));
    });
  }

  function send(caption: string, consent: boolean) {
    return run(async (signal) => {
      const loaded = live.current;
      if (!loaded?.prepared || !consent) return;
      const job = loaded.attempts ? loaded : { ...loaded, consent, caption: caption.trim() };
      if (job.attempts && !await verify(job)) return;
      const sending = await persist({ ...job, attempts: job.attempts + 1, lastAttempt: Date.now() }, 'UPLOADING');
      setProgress(0);
      const onProgress = (percent: number) => { if (safe()) setProgress(percent); };
      try {
        await postMoment(sending, onProgress, signal);
      } catch (failure) {
        if (signal.aborted || !safe() || !await verify(sending)) return;
        throw failure;
      }
      if (await verify(sending)) throw new Error('사진을 아직 게시하지 못했어요. 다시 확인해 주세요.');
    });
  }

  function discard() {
    return run(async () => {
      const job = live.current;
      if (!job) return;
      if (job.attempts) {
        const status = await verify(job);
        if (!status) return;
        await removeMoment(job, 'discard');
      }
      await persist(job, 'CANCELLED');
      await removeDraft(job);
      update(undefined);
    });
  }

  function keep(caption: string) {
    return run(async () => {
      const job = live.current;
      if (job && !job.attempts) await persist({ ...job, caption: caption.trim() }, job.state);
    });
  }

  return { draft, ready, busy, progress, error, preview, pick, retryPreparation, send, check, discard, keep };
}
