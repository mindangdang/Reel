import { z } from 'zod';

/**
 * Versioned push payload contract (V17.3 Workstream C).
 *
 * The server (push-dispatch) and the iOS Notification Service Extension both
 * validate against this shape; the extension re-implements the same checks in
 * Swift because it cannot import TypeScript. Keep the three in sync and bump
 * `v` for any incompatible change.
 *
 * Privacy rules baked into the contract:
 * - IDs are opaque UUIDs only. No phone numbers, coordinates, tokens, or
 *   profile fields beyond the sender display name already shown in chat.
 * - `avatarUrl` is a short-lived, single-object signed URL minted at dispatch
 *   time after an authorization recheck; never a permanent public URL.
 * - `preview` is present only when the recipient opted in to message previews;
 *   otherwise the generic body text is used.
 */

const PUSH_CONTRACT_VERSION = 1 as const;

const uuid = z.uuid();
const boundedText = (max: number) => z.string().min(1).max(max);

const communicationKindSchema = z.enum(['direct_message', 'group_message', 'moment_reply']);
type CommunicationKind = z.infer<typeof communicationKindSchema>;

/** Event kinds that must never be dressed up as a person (ordinary push only). */
const ordinaryKindSchema = z.enum([
  'invite', 'matching', 'appointment', 'deposit', 'checkin', 'system', 'digest', 'reaction', 'moment_post',
]);

const pushEventKindSchema = z.union([communicationKindSchema, ordinaryKindSchema]);
type PushEventKind = z.infer<typeof pushEventKindSchema>;

export function isCommunicationEligible(kind: PushEventKind): kind is CommunicationKind {
  return communicationKindSchema.safeParse(kind).success;
}

const participantSchema = z.object({
  id: uuid,
  name: boundedText(40),
}).strict();

const reelCommSchema = z.object({
  v: z.literal(PUSH_CONTRACT_VERSION),
  kind: communicationKindSchema,
  eventId: uuid,
  messageId: uuid,
  sender: z.object({
    id: uuid,
    name: boundedText(40),
    // Short-lived signed thumbnail URL (https only, minted per dispatch).
    avatarUrl: z.url().refine((value) => value.startsWith('https://'), 'https only').optional(),
    avatarExpiresAt: z.iso.datetime({ offset: true }).optional(),
  }).strict(),
  conversation: z.object({
    id: uuid,
    type: z.enum(['direct', 'group']),
    groupName: boundedText(60).optional(),
    // Other participants besides sender and recipient (group only, capped).
    others: z.array(participantSchema).max(8).optional(),
  }).strict(),
  preview: z.string().max(160).optional(),
  // In-app destination, validated again against the allowlist before routing.
  path: boundedText(200),
}).strict().superRefine((value, ctx) => {
  if (value.kind === 'direct_message' && value.conversation.type !== 'direct') {
    ctx.addIssue({ code: 'custom', path: ['conversation', 'type'], message: 'direct_message requires a direct conversation' });
  }
  if (value.kind !== 'direct_message' && value.conversation.type !== 'group') {
    ctx.addIssue({ code: 'custom', path: ['conversation', 'type'], message: 'group events require a group conversation' });
  }
  if (value.sender.avatarUrl && !value.sender.avatarExpiresAt) {
    ctx.addIssue({ code: 'custom', path: ['sender', 'avatarExpiresAt'], message: 'avatarUrl requires an expiry' });
  }
  if (value.conversation.others?.some((other) => other.id === value.sender.id)) {
    ctx.addIssue({ code: 'custom', path: ['conversation', 'others'], message: 'sender must not repeat in others' });
  }
});

/** `data` object attached to every Expo push message we send. */
const pushDataSchema = z.object({
  v: z.literal(PUSH_CONTRACT_VERSION),
  eventId: uuid,
  kind: pushEventKindSchema,
  path: boundedText(200).optional(),
  conversationId: uuid.optional(),
  reelComm: reelCommSchema.optional(),
}).strict().superRefine((value, ctx) => {
  if (value.reelComm) {
    if (!isCommunicationEligible(value.kind)) {
      ctx.addIssue({ code: 'custom', path: ['reelComm'], message: 'ordinary events must not carry reelComm' });
    }
    if (value.reelComm.eventId !== value.eventId || value.reelComm.kind !== value.kind) {
      ctx.addIssue({ code: 'custom', path: ['reelComm'], message: 'reelComm must match the envelope event' });
    }
  }
});
type PushData = z.infer<typeof pushDataSchema>;

export function parsePushData(raw: unknown): PushData | null {
  const parsed = pushDataSchema.safeParse(raw);
  return parsed.success ? parsed.data : null;
}

/**
 * Destination allowlist for tap routing. Mirrors the in-app notification
 * inbox destinations; anything else (external URLs, unknown routes, malformed
 * ids) falls back to the notification inbox instead of navigating blindly.
 */
const DETAIL_ROUTE = /^\/(group|meeting|activity|lightning|group-applications|group-recruitment|profile)\/([^/?#]+)$/;
const STATIC_ROUTES = new Set([
  '/notifications', '/groups', '/group-applications', '/conversations', '/friend-invites',
  '/friends', '/meetings', '/socialing', '/settings', '/my-group',
]);

export function validatedDestination(path: string | null | undefined): string {
  if (!path || path.length > 200 || path.includes('://') || path.startsWith('//')) return '/notifications';
  if (STATIC_ROUTES.has(path)) return path;
  const detail = path.match(DETAIL_ROUTE);
  if (detail && uuid.safeParse(detail[2]).success) return path;
  return '/notifications';
}

/**
 * Foreground suppression: while the recipient is already looking at the
 * conversation a message belongs to, do not banner/sound/badge it again.
 * The message itself still arrives through the normal realtime/inbox path.
 */
export function shouldSuppressForeground(data: PushData | null, activePath: string | null): boolean {
  if (!data || !activePath) return false;
  const target = data.reelComm?.path ?? data.path;
  return Boolean(target) && validatedDestination(target) === activePath && activePath !== '/notifications';
}

/** Dedupe key for tap handling across fg/bg/terminated delivery paths. */
export function tapDedupeKey(notificationId: string, data: PushData | null): string {
  return `${notificationId}:${data?.eventId ?? 'unknown'}`;
}

/**
 * Account-switch isolation decision for the locally stored device token.
 * A token registered under account A must be re-registered (which reassigns
 * it server-side) before account B can receive anything on this device, and
 * must never keep receiving A's private messages in the meantime. The server
 * enforces the same rule at dispatch by rechecking token ownership.
 */
type TokenSyncAction = 'register' | 'keep' | 'detach-stale';
export function tokenSyncAction(stored: { token: string; uid: string } | null, currentUid: string | null, freshToken: string | null): TokenSyncAction {
  if (!currentUid) return stored ? 'detach-stale' : 'keep';
  if (!freshToken) return 'keep';
  if (!stored || stored.uid !== currentUid || stored.token !== freshToken) return 'register';
  return 'keep';
}
