import { useMutation, useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { activitySchema } from '@/features/activities/api';
import { idSchema, type RpcBody } from '@/infrastructure/supabase/contracts';
import { rpcOutput, rpcCall } from '@/infrastructure/supabase/rpc';
import { invalidateAccountQueries, isCurrentAccount, useApp } from '@/lib/api';

export const accessSchema = z.object({ allowed: z.boolean(), super: z.boolean() });
export const jobSchema = z.array(z.object({
  id: idSchema, source_id: z.string(), slot: z.string(), status: z.string(), attempt: z.int(), failure: z.string().nullable(), imported: z.int(),
}));
export const sourceSchema = z.array(z.object({
  id: z.string(), title: z.string(), license: z.string(), enabled: z.boolean(), host: z.string().nullable(), fixture: z.boolean(), cap: z.int(),
}));
export const reportSchema = z.array(z.object({ id: idSchema, title: z.string(), count: z.int() }));
export const flagSchema = z.record(z.string(), z.boolean());
export const metricsSchema = z.object({ from: z.string(), mode: z.string(), repeatOfflineUsers: z.int(), events: z.record(z.string(), z.int()) });
const itemSchema = activitySchema.extend({
  sourceId: z.string(), revision: z.string(), lat: z.number().nullable(), lon: z.number().nullable(),
});
export type EditableActivity = z.infer<typeof itemSchema>;

export function useContentOperation<Schema extends z.ZodType>(action: string, schema: Schema, enabled: boolean, body: RpcBody = {}) {
  const uid = useApp((state) => state.uid);
  return useQuery({ queryKey: [uid, 'content_operations', action, body], enabled: Boolean(uid && enabled),
    queryFn: () => rpcOutput('content_operation', action, body, schema) });
}

export function useOperationItem(id: string) {
  const uid = useApp((state) => state.uid);
  return useQuery({ queryKey: [uid, 'content_operations', 'item', id], enabled: Boolean(uid && id),
    queryFn: async () => {
      return rpcCall('content_operation_item', { activity_id: id }, itemSchema,
        { fallback: '콘텐츠를 편집할 수 없어요.' });
    } });
}

export function useOperationWrite() {
  return useMutation({
    mutationFn: ({ action, body }: { action: string; body: RpcBody }) =>
      rpcOutput('content_operation_write', action, body, z.object({ ok: z.boolean(), id: idSchema.optional() })),
    onMutate: () => useApp.getState().uid,
    onSuccess: async (_value, _request, uid) => {
      if (!isCurrentAccount(uid)) return;
      await invalidateAccountQueries(uid, ['content_operations', 'activity_feed', 'activity_detail', 'experience_flags']);
    },
  });
}
