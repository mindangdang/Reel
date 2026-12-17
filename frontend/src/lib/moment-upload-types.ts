import { z } from 'zod';

export type MomentUploadState = 'DRAFT' | 'PREPARING' | 'READY' | 'UPLOADING' | 'VERIFYING' | 'PUBLISHED' | 'FAILED' | 'CANCELLED';

export type MomentDraft = {
  /** Manifest schema version; absent in pre-V17.4 drafts (treated as 1). */
  schemaVersion?: 1;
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

export type LocalImage = { uri: string; bytes?: number; release: () => void };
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

/** Draft retention limits (spec 7.10). */
export const DRAFT_LIMITS = {
  perAccount: 5,
  aggregateBytes: 150 * 1024 * 1024,
  tempMaxAgeMs: 24 * 60 * 60 * 1000,
  abandonedMaxAgeMs: 7 * 24 * 60 * 60 * 1000,
} as const;

const uuid = z.string().uuid();

const draftSchema = z.object({
  schemaVersion: z.literal(1).optional(),
  id: uuid,
  uid: uuid,
  room: uuid,
  missionId: z.string().max(200).nullable(),
  caption: z.string().max(500),
  consent: z.boolean(),
  createdAt: z.number().int().positive(),
  width: z.number().int().min(1).max(20000),
  height: z.number().int().min(1).max(20000),
  prepared: z.boolean(),
  byteLength: z.number().int().min(0).max(maxPhotoBytes).optional(),
  state: z.enum(['DRAFT', 'PREPARING', 'READY', 'UPLOADING', 'VERIFYING', 'PUBLISHED', 'FAILED', 'CANCELLED']),
  attempts: z.number().int().min(0).max(1000),
  lastAttempt: z.number().int().positive().optional(),
});

/**
 * Validate a persisted draft manifest. Corrupted or foreign records are
 * rejected outright; file paths are always derived from the validated
 * identities, never trusted from local metadata.
 */
export function parseDraft(raw: unknown, uid: string, room: string): MomentDraft | undefined {
  const parsed = draftSchema.safeParse(raw);
  if (!parsed.success) return undefined;
  const draft = parsed.data;
  if (draft.uid !== uid || draft.room !== room) return undefined;
  return draft;
}

export function isUuid(value: string) {
  return uuid.safeParse(value).success;
}

/** Abandoned = never attempted and older than the retention window. */
export function isAbandonedDraft(draft: MomentDraft, now: number) {
  return draft.attempts === 0 && now - draft.createdAt > DRAFT_LIMITS.abandonedMaxAgeMs;
}

export function draftBudgetExceeded(existing: readonly MomentDraft[], candidateBytes: number) {
  if (existing.length >= DRAFT_LIMITS.perAccount) return true;
  const total = existing.reduce((sum, draft) => sum + (draft.byteLength ?? 0), 0);
  return total + candidateBytes > DRAFT_LIMITS.aggregateBytes;
}
