import AsyncStorage from '@react-native-async-storage/async-storage';
import { Directory, File, Paths, UploadType } from 'expo-file-system';
import { type LocalImage, type MomentDraft, type UploadPhoto, draftKey, maxPhotoBytes, uploadPercent } from './moment-upload-types';

function files(draft: MomentDraft) {
  const folder = new Directory(Paths.document, 'moment-uploads');
  const basename = [draft.uid, draft.room, draft.id].join('-');
  return { folder, original: new File(folder, basename + '.source'), optimized: new File(folder, basename + '.jpg') };
}

export async function loadDraft(uid: string, room: string): Promise<MomentDraft | undefined> {
  const data = await AsyncStorage.getItem(draftKey(uid, room));
  if (!data) return undefined;
  const draft: MomentDraft = JSON.parse(data);
  if (draft.uid !== uid || draft.room !== room) return undefined;
  return draft;
}

export function saveDraft(draft: MomentDraft) {
  return AsyncStorage.setItem(draftKey(draft.uid, draft.room), JSON.stringify(draft));
}

export async function saveOriginal(draft: MomentDraft, uri: string) {
  const { folder, original } = files(draft);
  folder.create({ idempotent: true, intermediates: true });
  await new File(uri).copy(original);
  try {
    await saveDraft(draft);
  } catch (error) {
    if (original.exists) await original.delete();
    throw error;
  }
}

export async function saveOptimized(draft: MomentDraft, uri: string, maxBytes: number) {
  const { optimized } = files(draft);
  const resized = new File(uri);
  try {
    if (resized.size > maxBytes) throw new Error('사진이 너무 커요. 다른 사진을 선택해 주세요.');
    if (optimized.exists) optimized.delete();
    await resized.copy(optimized);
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
  return { uri: file.uri, release: () => undefined };
}

export const uploadOptimized: UploadPhoto = async (draft, url, headers, onProgress, signal) => {
  const { optimized } = files(draft);
  if (!optimized.exists || !optimized.size || optimized.size > maxPhotoBytes) {
    throw new Error('기기에 준비한 사진을 찾을 수 없어요.');
  }
  return optimized.upload(url, {
    headers, signal, uploadType: UploadType.BINARY_CONTENT, sessionType: 'foreground',
    onProgress: ({ bytesSent, totalBytes }) => onProgress(uploadPercent(bytesSent, totalBytes)),
  });
};

export async function removeDraft(draft: MomentDraft) {
  const { original, optimized } = files(draft);
  for (const file of [optimized, original]) {
    if (file.exists) await file.delete();
  }
  const current = await loadDraft(draft.uid, draft.room);
  if (current?.id === draft.id) await AsyncStorage.removeItem(draftKey(draft.uid, draft.room));
}
