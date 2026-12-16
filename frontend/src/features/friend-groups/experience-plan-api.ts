import { useQuery } from '@tanstack/react-query';
import { useIsFocused } from 'expo-router';
import { z } from 'zod';
import { idSchema } from '@/infrastructure/supabase/contracts';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { useApp } from '@/lib/api';

const option = z.object({
  activity: z.string(), label: z.string(), venue: z.string(), place: z.string(), address: z.string(),
  startsAt: z.string(), endsAt: z.string(), minutes: z.number(), normalPrice: z.number(), finalPrice: z.number(),
  bookingRequired: z.boolean(), fixture: z.boolean(), benefitId: idSchema.nullable(), benefitTitle: z.string().nullable(),
  benefitTerms: z.string().nullable(), benefitExpiresAt: z.string().nullable(), benefitMinimum: z.number().nullable(),
});
const plan = z.object({
  options: z.array(option), appointment: idSchema.nullable(), version: z.number().nullable(),
  followup: z.boolean(), canChoose: z.boolean(), commonInterests: z.array(z.string()),
  canAddAvailability: z.boolean(), availabilityCount: z.number(),
  directEnabled: z.boolean().default(false), directBudget: z.number().nullable().default(null),
}).nullable();
export type PlanOption = z.infer<typeof option>;

export function useExperiencePlan(match?: string | null, activity?: string) {
  const uid = useApp((state) => state.uid);
  const focused = useIsFocused();
  return useQuery({
    queryKey: [uid, 'socialing_plan', match, activity ?? ''],
    placeholderData: (previous) => previous,
    enabled: Boolean(uid && match) && focused,
    refetchInterval: 10_000,
    queryFn: () => rpcOutput('socialing_plan', 'list', { match, activity }, plan),
  });
}
