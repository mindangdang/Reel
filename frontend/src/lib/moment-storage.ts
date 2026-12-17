import AsyncStorage from '@react-native-async-storage/async-storage';
import { Directory, File, Paths, UploadType } from 'expo-file-system';
import {
  DRAFT_LIMITS, draftBudgetExceeded, draftKey, isAbandonedDraft, isUuid, maxPhotoBytes, parseDraft,
  uploadPercent, type LocalImage, type MomentDraft, type UploadPhoto,
} from './moment-upload-types';

/**
 * Native Moment draft storage (V17.4 Phase 4). Files live in the app-sandbox
 * document directory under names derived only from validated UUID identities;
 * paths from local metadata are never trusted. Writes go to a temporary file,
 * are validated, then promoted; the manifest updates only after the file is
 * ready. Backup exclusion is not claimed (no verified mechanism here).
 */

function files(draft: MomentDraft) {
  if (!isUuid(draft.uid) || !isUuid(draft.room) || !isUuid(draft.id)) {
    throw new Error('사진 정보를 확인해 주세요.');
  }
  const folder = new Directory(Paths.document, 'moment-uploads');
  const basename = [draft.uid, draft.room, draft.id].join('-');
  return {
    folder,
    original: new File(folder, basename + '.source'),
    optimized: new File(folder, basename + '.jpg'),
    originalTemp: new File(folder, basename + '.source.tmp'),
    optimizedTemp: new File(folder, basename + '.jpg.tmp'),
  };
}

async function accountDrafts(uid: string): Promise<MomentDraft[]> {
  const keys = (await AsyncStorage.getAllKeys()).filter((key) => key.startsWith('moment:' + uid + ':'));
  if (!keys.length) return [];
  const pairs = await AsyncStorage.multiGet(keys);
  return pairs.flatMap(([key, raw]) => {
    if (!raw) return [];
    try {
      const draft = parseDraft(JSON.parse(raw), uid, key.slice(('moment:' + uid + ':').length));
      return draft ? [draft] : [];
    } catch { return []; }
  });
}

export async function loadDraft(uid: string, room: string): Promise<MomentDraft | undefined> {
  const data = await AsyncStorage.getItem(draftKey(uid, room));
  if (!data) return undefined;
  let draft: MomentDraft | undefined;
  try {
    draft = parseDraft(JSON.parse(data), uid, room);
  } catch { draft = undefined; }
  if (!draft) {
    await AsyncStorage.removeItem(draftKey(uid, room)).catch(() => undefined);
    return undefined;
  }
  return draft;
}

export type DraftRecovery = { draft: MomentDraft; originalExists: boolean; preparedExists: boolean };

export async function recoverDraft(uid: string, room: string): Promise<DraftRecovery | undefined> {
  const draft = await loadDraft(uid, room);
  if (!draft) return undefined;
  const { original, optimized, originalTemp, optimizedTemp } = files(draft);
  for (const temp of [originalTemp, optimizedTemp]) {
    if (temp.exists) { try { temp.delete(); } catch { /* reconciled next load */ } }
  }
  return { draft, originalExists: original.exists, preparedExists: optimized.exists && optimized.size > 0 };
}

export function saveDraft(draft: MomentDraft) {
  return AsyncStorage.setItem(draftKey(draft.uid, draft.room), JSON.stringify({ ...draft, schemaVersion: 1 }));
}

async function promote(source: File, temp: File, final: File) {
  if (temp.exists) await temp.delete();
  await source.copy(temp);
  if (!temp.exists || temp.size === 0) throw new Error('사진을 저장하지 못했어요. 다시 선택해 주세요.');
  if (final.exists) await final.delete();
  await temp.move(final);
}

export async function saveOriginal(draft: MomentDraft, uri: string) {
  const existing = (await accountDrafts(draft.uid)).filter((item) => item.id !== draft.id);
  const source = new File(uri);
  if (draftBudgetExceeded(existing, source.size ?? 0)) {
    throw new Error('기기에 저장된 사진 초안이 너무 많아요. 기존 초안을 먼저 정리해 주세요.');
  }
  const { folder, original, originalTemp } = files(draft);
  folder.create({ idempotent: true, intermediates: true });
  await promote(source, originalTemp, original);
  try {
    await saveDraft(draft);
  } catch (error) {
    if (original.exists) await original.delete();
    throw error;
  }
}

export async function saveOptimized(draft: MomentDraft, uri: string, maxBytes: number) {
  const { optimized, optimizedTemp } = files(draft);
  const resized = new File(uri);
  try {
    if (resized.size > maxBytes) throw new Error('사진이 너무 커요. 다른 사진을 선택해 주세요.');
    await promote(resized, optimizedTemp, optimized);
  } finally {
    if (resized.exists) resized.delete();
  }
  const ready = { ...draft, byteLength: optimized.size, prepared: true, state: 'READY' as const };
  await saveDraft(ready);
  return ready;
}

export async function localImage(draft: MomentDraft): Promise<LocalImage> {
  const { original, optimized } = files(draft);
  const file = draft.prepared ? optimized : original;
  if (!file.exists) throw new Error('기기에서 저장한 사진을 찾을 수 없어요.');
  return { uri: file.uri, bytes: file.size, release: () => undefined };
}

export const uploadOptimized: UploadPhoto = async (draft, url, headers, onProgress, signal) => {
  const { optimized } = files(draft);
  if (!optimized.exists || !optimized.size || optimized.size > maxPhotoBytes) {
    throw new Error('기기에 준비한 사진을 찾을 수 없어요.');
  }
  if (draft.byteLength && optimized.size !== draft.byteLength) {
    throw new Error('준비한 사진이 바뀌었어요. 다시 준비해 주세요.');
  }
  return optimized.upload(url, {
    headers, signal, uploadType: UploadType.BINARY_CONTENT, sessionType: 'foreground',
    onProgress: ({ bytesSent, totalBytes }) => onProgress(uploadPercent(bytesSent, totalBytes)),
  });
};

export async function removeDraft(draft: MomentDraft) {
  const { original, optimized, originalTemp, optimizedTemp } = files(draft);
  for (const file of [optimized, original, optimizedTemp, originalTemp]) {
    if (file.exists) await file.delete();
  }
  const current = await loadDraft(draft.uid, draft.room);
  if (current?.id === draft.id) await AsyncStorage.removeItem(draftKey(draft.uid, draft.room));
}

/** Bounded cleanup: stale temps (>24h), abandoned never-attempted drafts (>7d). */
export async function sweepDrafts(uid: string, now = Date.now()) {
  const folder = new Directory(Paths.document, 'moment-uploads');
  if (folder.exists) {
    for (const item of folder.list()) {
      if (!(item instanceof File) || !item.name.endsWith('.tmp')) continue;
      const modified = item.info().modificationTime;
      if (modified && now - modified > DRAFT_LIMITS.tempMaxAgeMs) { try { item.delete(); } catch { /* retry next sweep */ } }
    }
  }
  for (const draft of await accountDrafts(uid)) {
    if (isAbandonedDraft(draft, now)) await removeDraft(draft).catch(() => undefined);
  }
}

/** Explicit logout: sensitive draft files must not remain on a shared device. */
export async function clearMomentDrafts(uid: string) {
  for (const draft of await accountDrafts(uid)) {
    await removeDraft(draft).catch(() => undefined);
  }
}
