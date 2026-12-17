import { type InfiniteData, useInfiniteQuery, useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { z } from 'zod';
import { idSchema } from '@/infrastructure/supabase/contracts';
import { rpcOutput, rpcCall } from '@/infrastructure/supabase/rpc';
import { useApp } from '@/lib/api';

import { trustSchema } from './contract';

const fieldSchema = z.object({ key: z.string(), value: z.string() });
const ownSchema = z.object({ lifestyle: z.array(fieldSchema.extend({ public: z.boolean() })), trust: trustSchema });
const profileSchema = z.object({ lifestyle: z.array(fieldSchema.extend({ common: z.boolean() })), trust: trustSchema });
const wishlistSchema = z.object({
  items: z.array(z.object({ id: idSchema, title: z.string(), kind: z.enum(['EVENT', 'ACTIVITY_RECIPE']), common: z.boolean() })),
  nextOffset: z.int().nullable(),
});
type WishlistPage = z.infer<typeof wishlistSchema> | null;

const friendTeam = z.object({
  enabled: z.boolean(), complete: z.boolean(), setupFinished: z.boolean().optional(), token: z.string().nullable().optional(),
  friends: z.array(z.object({ id: idSchema, name: z.string() })),
  invites: z.array(z.object({ id: idSchema, expiresAt: z.string(),
    state: z.enum(['PENDING', 'ACCEPTED', 'DECLINED', 'CANCELLED', 'EXPIRED']) })),
});
type TeamAction = { action: 'invite' } | { action: 'accept' | 'decline'; token: string } |
  { action: 'cancel' | 'disconnect'; id: string };

export function useTeamOnboarding(uid: string | null) {
  return useQuery({
    queryKey: [uid, 'v15_team_onboarding'], enabled: Boolean(uid),
    queryFn: () => rpcOutput('v15_team_onboarding', 'status', {}, friendTeam),
    refetchInterval: ({ state }) => state.data?.invites.some((invite) => invite.state === 'PENDING') ? 5_000 : false,
  });
}

export function useTeamOnboardingWrite(uid: string | null) {
  const cache = useQueryClient();
  return useMutation({
    mutationFn: ({ action, ...body }: TeamAction) => rpcOutput('v15_team_onboarding', action, body, friendTeam),
    onSuccess: ({ token: _token, ...data }) => {
      if (uid !== useApp.getState().uid) return;
      cache.setQueryData([uid, 'v15_team_onboarding'], data);
      void Promise.all(['socialing', 'socialing-peers', 'friend_points'].map((key) =>
        cache.invalidateQueries({ queryKey: [uid, key] })));
    },
  });
}

const friendInvitePreview = z.object({
  state: z.enum(['valid', 'expired', 'consumed', 'cancelled', 'self', 'unavailable']),
  expiresAt: z.string().optional(),
});

export function useFriendTeamInvite(token?: string) {
  // The preview state depends on who is signed in (own link, blocked pair),
  // so the cache key carries the uid and never reuses an anonymous verdict.
  const uid = useApp((state) => state.uid);
  return useQuery({
    queryKey: [uid, 'v15_team_invite_preview', token], enabled: Boolean(token), retry: false,
    queryFn: async () => {
      return rpcCall('v15_team_invite_preview', { invite: token ?? '' },
        friendInvitePreview, { fallback: '친구 초대장을 불러오지 못했어요.' });
    },
  });
}

export function useOwnSocialProfile() {
  const uid = useApp((state) => state.uid);
  const cache = useQueryClient();
  const key = [uid, 'lifestyle_mine'];
  const result = useQuery({ queryKey: key, enabled: Boolean(uid), queryFn: () => rpcOutput('social_profile', 'mine', {}, ownSchema) });
  const save = useMutation({
    mutationFn: ({ key, value, public: shared }: { key: string; value: string | null; public?: boolean }) =>
      rpcOutput('social_profile', 'set_lifestyle', { key, value, public: shared }, ownSchema),
    onSuccess: (data) => { if (uid === useApp.getState().uid) cache.setQueryData(key, data); },
  });
  return { result, save };
}

export function useSocialProfile(id?: string) {
  const uid = useApp((state) => state.uid);
  return useQuery({
    queryKey: [uid, 'social_profile', id], enabled: Boolean(uid && id), refetchInterval: 30_000,
    queryFn: () => rpcOutput('social_profile', 'view', { id }, profileSchema.nullable()),
  });
}

export function useWishlist(id: string, full: boolean) {
  const uid = useApp((state) => state.uid);
  const key = [uid, 'social_wishlist', id, full] as const;
  return useInfiniteQuery<WishlistPage, Error, InfiniteData<WishlistPage, number>, typeof key, number>({
    queryKey: key, enabled: Boolean(uid && id), initialPageParam: 0,
    refetchInterval: 15_000,
    placeholderData: (previous, query) => query?.queryKey[0] === uid && query?.queryKey[2] === id ? previous : undefined,
    queryFn: ({ pageParam }) => rpcOutput('social_profile', 'wishlist', { id, full, offset: pageParam }, wishlistSchema.nullable()),
    getNextPageParam: (last) => last?.nextOffset ?? undefined,
  });
}
