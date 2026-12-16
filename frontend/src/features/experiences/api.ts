import { useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { type RpcBody } from '@/infrastructure/supabase/contracts';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { useApp } from '@/lib/api';

const windowSchema = z.object({ startsAt: z.string(), endsAt: z.string(), budget: z.int().nullable() });
export const journeyLifestyleSchema = z.object({ key: z.string(), value: z.string(), common: z.boolean() });
const schemas = {
  availability: windowSchema.partial().extend({
    now: z.string(), startsAt: z.string().nullable(), endsAt: z.string().nullable(),
  }),
  followup: z.object({ eligible: z.boolean(), submitted: z.boolean() }),
  preferences: z.object({
    groups: z.boolean(), meetings: z.boolean(), saved_events: z.boolean(), trends: z.boolean(), quests: z.boolean(),
    followups: z.boolean(), quiet_from: z.int().nullable(), quiet_until: z.int().nullable(),
  }),
};

export function useGroupExperience<Action extends keyof typeof schemas>(action: Action, body: RpcBody = {}, enabled = true) {
  const uid = useApp((state) => state.uid);
  type Result = z.output<(typeof schemas)[Action]>;
  return useQuery<Result, Error>({
    queryKey: [uid, 'group_experience', action, body],
    enabled: Boolean(uid) && enabled,
    queryFn: () => rpcOutput('group_experience_read', action, body, schemas[action]) as Promise<Result>,
  });
}
