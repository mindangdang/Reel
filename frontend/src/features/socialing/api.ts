import { useMutation, useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { queryClient, useApp } from '@/lib/api';
import type { RpcBody } from '@/infrastructure/supabase/contracts';
import { rpcOutput, rpcCall } from '@/infrastructure/supabase/rpc';
import { districts, roundSchema, unitSchema } from './contract';

const pending = ['PENDING', 'ACCEPTED', 'WAITING'];
export const hasOpenSocialing = (state?: string) => state !== undefined && pending.includes(state);

export function useSocialingStatus(enabled: boolean) {
  const uid = useApp((state) => state.uid);
  return useQuery({
    queryKey: [uid, 'socialing'], enabled: Boolean(uid && enabled),
    queryFn: () => rpcOutput('socialing', 'status', {}, unitSchema.nullable()),
    refetchInterval: (query) => hasOpenSocialing(query.state.data?.state) ? 15_000 : false,
  });
}

export function useSocialingPeers(enabled: boolean) {
  const uid = useApp((state) => state.uid);
  return useQuery({
    queryKey: [uid, 'socialing-peers'], enabled: Boolean(uid && enabled),
    queryFn: () => rpcOutput('socialing', 'peers', {}, z.array(z.object({ id: z.uuid(), name: z.string() }))),
  });
}

export function useSocialingDistricts(enabled: boolean) {
  const uid = useApp((state) => state.uid);
  return useQuery({ queryKey: [uid, 'socialing-districts'], enabled: Boolean(uid && enabled),
    queryFn: () => rpcOutput('socialing', 'districts', {}, z.array(z.enum(districts))) });
}

export function useInvitePreview(token?: string) {
  return useQuery({
    queryKey: ['socialing-invite', token], enabled: Boolean(token), retry: false,
    queryFn: async () => {
      return rpcCall('socialing_invite_preview', { invite: token ?? '' },
        z.object({ activity: z.string(), minutes: z.number(), expiresAt: z.string() }).nullable(),
        { fallback: '초대장을 불러오지 못했어요.' });
    },
  });
}

type Action = 'start_team' | 'solo' | 'invite' | 'invite_peer' | 'accept_link' | 'accept_peer' | 'rotate_link' | 'confirm' | 'revise' | 'decline' | 'cancel';
export function useSocialingWrite() {
  const uid = useApp((state) => state.uid);
  return useMutation({
    mutationFn: ({ action, body }: { action: Action; body: RpcBody }) => rpcOutput('socialing', action, body, unitSchema),
    onSuccess: ({ token: _token, ...status }) => {
      if (uid && uid === useApp.getState().uid) {
        queryClient.setQueryData([uid, 'socialing'], status);
        if (status.v15) {
          void queryClient.invalidateQueries({ queryKey: [uid, 'socialing-round'] });
          void queryClient.invalidateQueries({ queryKey: [uid, 'socialing'] });
        }
      }
    },
  });
}

export function useSocialingRound(enabled: boolean, state?: string) {
  const uid = useApp((value) => value.uid);
  return useQuery({
    queryKey: [uid, 'socialing-round'], enabled: Boolean(uid && enabled),
    queryFn: () => rpcOutput('socialing', 'round_status', {}, roundSchema),
    refetchInterval: (query) => state === 'WAITING' && query.state.data?.enabled ? 15_000 : false,
  });
}

export function useRoundResponse() {
  const uid = useApp((state) => state.uid);
  return useMutation({
    mutationFn: ({ action, body }: { action: 'round_choices' | 'round_rematch'; body: RpcBody }) =>
      rpcOutput('socialing', action, body, roundSchema),
    onSuccess: (round) => {
      if (uid !== useApp.getState().uid) return;
      queryClient.setQueryData([uid, 'socialing-round'], round);
      void Promise.all(['socialing', 'friend_group', 'friend_points'].map((key) =>
        queryClient.invalidateQueries({ queryKey: [uid, key] })));
    },
  });
}
