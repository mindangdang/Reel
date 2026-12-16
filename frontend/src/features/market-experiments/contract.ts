import { z } from 'zod';

export const marketRegions = {
  'seoul-northwest': '서울 서북 생활권',
  'seoul-southwest': '서울 서남 생활권',
  'seoul-northeast': '서울 동북 생활권',
  'seoul-southeast': '서울 동남 생활권',
} as const;
export const marketSlots = { 'weekday-evening': '평일 저녁', weekend: '주말' } as const;
export const marketRegion = z.enum(Object.keys(marketRegions) as [keyof typeof marketRegions, ...(keyof typeof marketRegions)[]]);
export const marketSlot = z.enum(Object.keys(marketSlots) as [keyof typeof marketSlots, ...(keyof typeof marketSlots)[]]);
const activityId = z.string().regex(/^[a-z][a-z0-9-]{1,39}$/);
export const marketCell = z.object({ region: marketRegion, activity: activityId, slot: marketSlot });
export type MarketFilters = Partial<z.infer<typeof marketCell>>;

export const marketCohort = z.object({ cohort: z.enum(['A', 'B', 'C']) }).nullable();
const marketWait = z.object({
  id: z.uuid(), status: z.enum(['WAITING', 'READY', 'WITHDRAWN']), ...marketCell.shape,
});
export const marketOps = z.object({
  enabled: z.boolean(),
  canRunExperiment: z.boolean(),
  campaigns: z.array(marketCell.extend({ label: z.string(), enabled: z.boolean() })),
  activities: z.array(z.object({ id: activityId, label: z.string() })),
  queue: z.array(marketWait.extend({ canReview: z.boolean() })),
});
