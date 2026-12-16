import { useMutation, useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { idSchema, timeSchema, type RpcBody } from '@/infrastructure/supabase/contracts';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient } from '@/lib/api';

const lightningActivities = ['food', 'coffee', 'fitness', 'run', 'pc', 'walk', 'movie', 'study', 'popup', 'other'] as const;
const invitationLabels = { INVITED: '응답 대기', ACCEPTED: '수락', DECLINED: '거절', WITHDRAWN: '참석 취소', EXPIRED: '응답 만료' } as const;
export const lightningLabels = { PENDING: '응답 대기', CONFIRMED: '성립', COMPLETED: '만남 완료', CANCELLED: '취소됨', EXPIRED: '기간 만료' } as const;
export { invitationLabels };
const status = z.enum(['INVITED', 'ACCEPTED', 'DECLINED', 'WITHDRAWN', 'EXPIRED']);
const card = z.object({
  id: idSchema, version: z.int().positive(), status: z.enum(['PENDING', 'CONFIRMED', 'COMPLETED', 'CANCELLED', 'EXPIRED']), host: z.boolean(), hostName: z.string(),
  activity: z.enum(lightningActivities), venueId: idSchema, venue: z.string(), address: z.string(), note: z.string().nullable(),
  cost: z.int().nonnegative().nullable(), startsAt: timeSchema, respondBy: timeSchema, now: timeSchema,
  myStatus: status.nullable(), affirmed: z.boolean(),
  participants: z.array(z.object({
    id: idSchema, nickname: z.string(), photo: z.string(), role: z.enum(['HOST', 'CONFIRMED', 'CANDIDATE']),
  })).min(1).max(6),
  invitees: z.array(z.object({ id: idSchema, nickname: z.string(), status })).max(5),
});
export type Lightning = z.infer<typeof card>;
export type LightningAction = 'cancel' | 'accept' | 'decline' | 'withdraw' | 'complete';

export function useLightningList(uid?: string) {
  return useQuery({ queryKey: [uid, 'lightning', 'list'], enabled: Boolean(uid), refetchInterval: 15000,
    queryFn: () => rpcOutput('lightning_read', 'list', {}, z.array(card)) });
}

export function useLightningDetail(uid: string | undefined, id: string) {
  return useQuery({ queryKey: [uid, 'lightning', 'detail', id], enabled: Boolean(uid && id), refetchInterval: 15000,
    queryFn: () => rpcOutput('lightning_read', 'detail', { id }, card.nullable()) });
}

export function useLightningWrite(uid: string) {
  return useMutation({
    mutationFn: ({ action, body }: { action: LightningAction; body: RpcBody }) => rpcOutput('lightning_write', action, body, card),
    onSuccess: (result) => {
      queryClient.setQueryData([uid, 'lightning', 'detail', result.id], result);
      void queryClient.invalidateQueries({ queryKey: [uid, 'lightning'] });
      void queryClient.invalidateQueries({ queryKey: [uid, 'notifications'] });
    },
  });
}
