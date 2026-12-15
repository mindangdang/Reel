import { z } from 'zod';
import { availabilitySlot, purposeLabels, searchSchema } from '@/features/meeting-intents/contract';

export const situationIcons = ['coffee', 'sun', 'moon', 'activity', 'book-open', 'image', 'shopping-bag', 'map-pin', 'users', 'gift', 'grid'] as const;
const date = z.string().regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})$/)
  .refine((value) => Number.isFinite(Date.parse(value)));
export const situationMetadata = z.strictObject({
  description: z.string().trim().min(1).max(120),
  icon: z.enum(situationIcons),
  purpose: z.enum(Object.keys(purposeLabels) as (keyof typeof purposeLabels)[]),
  availability: z.array(availabilitySlot.refine((slot) => 'weekday' in slot && slot.startTime < slot.endTime)).max(6),
  days: z.array(z.int().min(1).max(7)).max(24),
  hours: z.array(z.int().min(0).max(23)).max(24),
  months: z.array(z.int().min(1).max(12)).max(24),
  startsAt: date.optional(), endsAt: date.optional(),
  tags: z.array(z.string().regex(/^[A-Za-z0-9-]{1,30}$/)).max(8),
  representative: z.boolean(), priority: z.int().min(-100).max(100),
  enabled: z.boolean(),
  requires: z.enum(['offline', 'activities', 'voice', 'online', 'dating']),
}).refine((item) => !item.startsAt || !item.endsAt || Date.parse(item.startsAt) < Date.parse(item.endsAt));

export type SituationMetadata = z.infer<typeof situationMetadata>;
export const reasonLabels = {
  wishlist: '저장한 놀거리와 관련 있어요', interest: '내 관심사와 맞아요', recent: '최근에 찾아본 활동이에요',
  recurring: '내가 꾸준히 하고 싶은 활동이에요', lifestyle: '내 생활 패턴과 맞아요', season: '이번 계절에 즐겨 보세요',
  time: '지금 찾기 좋은 활동이에요', day: '오늘 둘러보기 좋아요', discover: '동네에서 함께해 보세요',
} as const;
export type SituationCard = {
  id: string; kind: 'preset' | 'activity'; title: string; description?: string;
  icon: typeof situationIcons[number]; search: z.infer<typeof searchSchema>;
  eventId?: string; favorite: boolean; activityLabel: string;
  reason?: keyof typeof reasonLabels;
};
