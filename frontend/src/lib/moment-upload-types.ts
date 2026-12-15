export type MomentUploadState = 'DRAFT' | 'PREPARING' | 'READY' | 'UPLOADING' | 'VERIFYING' | 'PUBLISHED' | 'FAILED' | 'CANCELLED';

export type MomentDraft = {
  id: string;
  uid: string;
  room: string;
  missionId: string | null;
  caption: string;
  consent: boolean;
  createdAt: number;
  width: number;
  height: number;
  prepared: boolean;
  byteLength?: number;
  state: MomentUploadState;
  attempts: number;
  lastAttempt?: number;
};

export type LocalImage = { uri: string; release: () => void };
export const maxPhotoBytes = 950_000;
export type UploadPhoto = (
  draft: MomentDraft, url: string, headers: Record<string, string>, onProgress: (percent: number) => void, signal: AbortSignal,
) => Promise<{ status: number; body: string }>;

export function uploadPercent(loaded: number, total: number) {
  return Math.min(99, Math.floor(100 * loaded / Math.max(1, total)));
}

export function draftKey(uid: string, room: string) {
  return 'moment:' + uid + ':' + room;
}
