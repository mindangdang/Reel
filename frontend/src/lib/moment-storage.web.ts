import {
  draftBudgetExceeded, draftKey, isAbandonedDraft, maxPhotoBytes, parseDraft, uploadPercent,
  type LocalImage, type MomentDraft, type UploadPhoto,
} from './moment-upload-types';

type StoredDraft = { draft: MomentDraft; original?: Blob; optimized?: Blob };
let database: Promise<IDBDatabase> | undefined;

function openDatabase() {
  database ??= new Promise<IDBDatabase>((resolve, reject) => {
    const request = indexedDB.open('find-friend-moment-uploads', 1);
    request.onupgradeneeded = () => request.result.createObjectStore('room-drafts');
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  }).catch((error) => {
    database = undefined;
    throw error;
  });
  return database;
}

async function transact<T>(mode: 'readonly' | 'readwrite', operation: (store: IDBObjectStore) => IDBRequest<T>) {
  const db = await openDatabase();
  return new Promise<T>((resolve, reject) => {
    const transaction = db.transaction('room-drafts', mode);
    const request = operation(transaction.objectStore('room-drafts'));
    transaction.oncomplete = () => resolve(request.result);
    transaction.onabort = () => reject(transaction.error ?? request.error);
  });
}

function read(uid: string, room: string) {
  return transact<StoredDraft | undefined>('readonly', (store) => store.get(draftKey(uid, room)));
}

function replace(draft: MomentDraft, update: (old: StoredDraft | undefined) => StoredDraft | undefined) {
  return openDatabase().then((db) => new Promise<void>((resolve, reject) => {
    const transaction = db.transaction('room-drafts', 'readwrite');
    const store = transaction.objectStore('room-drafts');
    const key = draftKey(draft.uid, draft.room);
    const request = store.get(key) as IDBRequest<StoredDraft | undefined>;
    request.onsuccess = () => {
      const value = update(request.result);
      if (value) store.put(value, key);
      else store.delete(key);
    };
    transaction.oncomplete = () => resolve();
    transaction.onabort = () => reject(transaction.error ?? request.error);
  }));
}

export async function loadDraft(uid: string, room: string) {
  const stored = await read(uid, room);
  return stored ? parseDraft(stored.draft, uid, room) : undefined;
}

export type DraftRecovery = { draft: MomentDraft; originalExists: boolean; preparedExists: boolean };

export async function recoverDraft(uid: string, room: string): Promise<DraftRecovery | undefined> {
  const stored = await read(uid, room);
  const draft = stored ? parseDraft(stored.draft, uid, room) : undefined;
  if (!stored || !draft) return undefined;
  return { draft, originalExists: Boolean(stored.original?.size), preparedExists: Boolean(stored.optimized?.size) };
}

async function accountDrafts(uid: string): Promise<MomentDraft[]> {
  const db = await openDatabase();
  const keys = await new Promise<IDBValidKey[]>((resolve, reject) => {
    const request = db.transaction('room-drafts', 'readonly').objectStore('room-drafts').getAllKeys();
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
  const drafts: MomentDraft[] = [];
  for (const key of keys) {
    if (typeof key !== 'string' || !key.startsWith('moment:' + uid + ':')) continue;
    const room = key.slice(('moment:' + uid + ':').length);
    const draft = await loadDraft(uid, room);
    if (draft) drafts.push(draft);
  }
  return drafts;
}

export async function sweepDrafts(uid: string, now = Date.now()) {
  for (const draft of await accountDrafts(uid)) {
    if (isAbandonedDraft(draft, now)) await removeDraft(draft).catch(() => undefined);
  }
}

export async function clearMomentDrafts(uid: string) {
  for (const draft of await accountDrafts(uid)) {
    await removeDraft(draft).catch(() => undefined);
  }
}

export function saveDraft(draft: MomentDraft) {
  return replace(draft, (existing) => existing?.draft.id === draft.id ? { ...existing, draft } : existing);
}

export async function saveOriginal(draft: MomentDraft, uri: string) {
  const original = await (await fetch(uri)).blob();
  const existing = (await accountDrafts(draft.uid)).filter((item) => item.id !== draft.id);
  if (draftBudgetExceeded(existing, original.size)) {
    throw new Error('이 브라우저에 저장된 사진 초안이 너무 많아요. 기존 초안을 먼저 정리해 주세요.');
  }
  await replace(draft, (existing) => existing ?? { draft, original });
  if ((await loadDraft(draft.uid, draft.room))?.id !== draft.id) throw new Error('다른 탭에 작성 중인 사진이 있어요.');
}

export async function saveOptimized(draft: MomentDraft, uri: string, maxBytes: number) {
  const optimized = await fetch(uri).then((response) => response.blob()).finally(() => {
    if (uri.startsWith('blob:')) URL.revokeObjectURL(uri);
  });
  if (optimized.size > maxBytes) throw new Error('사진이 너무 커요. 다른 사진을 선택해 주세요.');
  const ready = { ...draft, byteLength: optimized.size, prepared: true, state: 'READY' as const };
  await replace(draft, (existing) => existing?.draft.id === draft.id ? { draft: ready, optimized } : existing);
  return ready;
}

export async function localImage(draft: MomentDraft): Promise<LocalImage> {
  const stored = await read(draft.uid, draft.room);
  const blob = draft.prepared ? stored?.optimized : stored?.original;
  if (!blob || stored?.draft.id !== draft.id) throw new Error('이 브라우저에 저장한 사진을 찾을 수 없어요.');
  const uri = URL.createObjectURL(blob);
  return { uri, release: () => URL.revokeObjectURL(uri) };
}

export const uploadOptimized: UploadPhoto = async (draft, url, headers, onProgress, signal) => {
  const stored = await read(draft.uid, draft.room);
  const blob = stored?.optimized;
  if (!blob?.size || blob.size > maxPhotoBytes || stored?.draft.id !== draft.id) {
    throw new Error('이 브라우저에 준비한 사진을 찾을 수 없어요.');
  }
  if (signal.aborted) throw new Error('전송이 중단됐어요.');
  return new Promise((resolve, reject) => {
    const xhr = new XMLHttpRequest();
    xhr.open('POST', url);
    for (const [key, value] of Object.entries(headers)) xhr.setRequestHeader(key, value);
    xhr.timeout = 60_000;
    const abort = () => xhr.abort();
    signal.addEventListener('abort', abort, { once: true });
    xhr.onloadend = () => signal.removeEventListener('abort', abort);
    xhr.upload.onprogress = (event) => {
      if (event.lengthComputable) onProgress(uploadPercent(event.loaded, event.total));
    };
    xhr.onload = () => resolve({ status: xhr.status, body: xhr.responseText });
    xhr.onerror = xhr.ontimeout = xhr.onabort = () => reject(new Error('연결을 확인한 뒤 다시 시도해 주세요.'));
    xhr.send(blob);
  });
};

export function removeDraft(draft: MomentDraft) {
  return replace(draft, (existing) => existing?.draft.id === draft.id ? undefined : existing);
}
