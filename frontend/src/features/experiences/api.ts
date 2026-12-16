import { useQueries, useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { idSchema, type RpcBody } from '@/infrastructure/supabase/contracts';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { useApp } from '@/lib/api';

const windowSchema = z.object({ startsAt: z.string(), endsAt: z.string(), budget: z.int().nullable() });
export const journeyLifestyleSchema = z.object({ key: z.string(), value: z.string(), common: z.boolean() });
// Read shapes kept only so obligations started before the group-experience
// surface retired (quest completion, role release, own memory note) can finish.
const plannerSchema = z.object({
  windows: z.array(windowSchema),
  activities: z.array(z.object({ id: idSchema, title: z.string(), roles: z.array(z.string()) })),
  roles: z.array(z.object({ role: z.string(), name: z.string(), mine: z.boolean() })),
});
const schemas = {
  availability: windowSchema.partial().extend({
    now: z.string(), startsAt: z.string().nullable(), endsAt: z.string().nullable(),
  }),
  followup: z.object({ eligible: z.boolean(), submitted: z.boolean() }),
  preferences: z.object({
    groups: z.boolean(), meetings: z.boolean(), saved_events: z.boolean(), trends: z.boolean(), quests: z.boolean(),
    followups: z.boolean(), quiet_from: z.int().nullable(), quiet_until: z.int().nullable(),
  }),
  quests: z.array(z.object({
    id: z.string(), title: z.string(), description: z.string(), activityId: idSchema,
    startedAt: z.string().nullable(), completedAt: z.string().nullable(),
  })),
  planner: plannerSchema,
  overview: z.object({
    memoryMeetings: z.array(z.object({
      id: idSchema, note: z.string().nullable(), revisit: z.boolean().nullable(), canWrite: z.boolean(),
    })),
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

// Planner roles are only readable per activity, so finishing a claimed role
// checks each activity the planner still lists for the group.
export function usePlannerRoles(groupId: string, activityIds: string[], enabled = true) {
  const uid = useApp((state) => state.uid);
  return useQueries({
    queries: activityIds.map((activityId) => ({
      queryKey: [uid, 'group_experience', 'planner', { groupId, activityId }],
      enabled: Boolean(uid) && enabled,
      queryFn: () => rpcOutput('group_experience_read', 'planner', { groupId, activityId }, plannerSchema),
    })),
  });
}
