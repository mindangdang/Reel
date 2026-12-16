import { z } from 'zod';
import { frequencyLabels, publicIntent } from '@/features/meeting-intents/contract';
import { trustSchema } from '@/features/social-profile/contract';
import { idSchema, timeSchema } from '@/infrastructure/supabase/contracts';
import { personCard } from '@/lib/app-contract';

const recruitmentStatus = z.enum(['CLOSED', 'OPEN', 'PAUSED']);
const qualification = z.enum(['eligible', 'checking', 'unavailable', 'closed']);
const frequency = z.enum(Object.keys(frequencyLabels) as (keyof typeof frequencyLabels)[]);
const activityId = z.string().min(1).max(64);
const group = z.object({ groupId: idSchema });
const application = z.object({ applicationId: idSchema });
export const statusLabels = {
  PENDING: '검토 대기', APPROVED: '초대 수락 대기', DECLINED: '이번 신청이 마무리됐어요',
  WITHDRAWN: '철회한 신청', EXPIRED: '신청 기간 종료', JOINED: '가입 완료', INVALIDATED: '신청 종료',
} as const;

const cardSchema = z.object({
  id: idSchema, name: z.string(), description: z.string(), activityIds: z.array(activityId),
  activityLabels: z.array(z.string()), activityTitle: z.string().nullable().optional(), area: z.string().nullable(),
  frequency: frequency.nullable(), memberCount: z.int(), slots: z.int(), hasMet: z.boolean(),
  meetingCount: z.int(), ageRange: z.string().nullable(), reasons: z.array(z.string()), status: recruitmentStatus,
});
const applicationSchema = z.object({
  id: idSchema, groupId: idSchema, groupName: z.string(), status: z.enum(Object.keys(statusLabels) as (keyof typeof statusLabels)[]),
  createdAt: timeSchema, expiresAt: timeSchema, inviteId: idSchema.nullable(), message: z.string().nullable(),
  applicant: personCard.nullable(), qualification: qualification.nullable(),
  intents: z.array(publicIntent.pick({ id: true, title: true, activities: true })).default([]),
  lifestyle: z.array(z.object({ key: z.string(), value: z.string(), common: z.boolean() })).default([]),
  wishlist: z.array(z.object({ id: idSchema, title: z.string() })).default([]),
  trust: trustSchema.nullish(),
});
export const requests = {
  detail: group, refresh: group.extend({ applicationId: idSchema.optional() }), mine: z.strictObject({}),
  summary: z.strictObject({}), manage: group, consent: group.extend({ agreed: z.boolean() }),
  // Closing an existing recruitment stays available; opening a new one is retired server-side.
  settings: group.extend({ status: z.enum(['PAUSED', 'CLOSED']) }),
  withdraw: application, review: application.extend({ decision: z.enum(['approve', 'decline']) }),
};
export const responses = {
  detail: z.object({ group: cardSchema.nullable(), state: qualification, application: applicationSchema.nullable() }),
  refresh: z.object({ state: qualification }),
  mine: z.array(applicationSchema), summary: z.object({ pending: z.int().nonnegative(), openGroupIds: z.array(idSchema) }),
  manage: z.object({ canManage: z.boolean(), consent: z.boolean(), status: recruitmentStatus,
    applications: z.array(applicationSchema) }),
  consent: z.object({ id: idSchema }), settings: z.object({ id: idSchema }),
  withdraw: applicationSchema, review: applicationSchema,
};

export type Application = z.infer<typeof applicationSchema>;
