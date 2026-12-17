import { useQuery } from '@tanstack/react-query';
import { Platform } from 'react-native';
import { z } from 'zod';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient, supabase, useApp } from '@/lib/api';
import { apiKey, apiUrl } from '@/lib/config';
import { uploadOptimized } from '@/lib/moment-storage';
import type { LocalImage, MomentDraft } from '@/lib/moment-upload-types';
import { publicationSchema, reactionSchema } from './moment-contract';

const configSchema = z.object({ enabled: z.boolean(), legacyPhoto: z.boolean().default(false) });
const reactionsSchema = z.object({ reactions: z.array(reactionSchema) });
type Access = { uid: string; room: string; id: string };

export function useMomentConfig(uid: string | null, room: string, enabled: boolean) {
  return useQuery({
    queryKey: [uid, 'moment-config', room],
    enabled: Boolean(uid && enabled),
    queryFn: () => rpcOutput('group_moments', 'config', { room }, configSchema),
    refetchInterval: 20_000,
  });
}

function checkedAccount(uid: string) {
  if (useApp.getState().uid !== uid) throw new Error('다시 로그인해 주세요.');
}

export function momentStatus({ uid, room, id }: Access) {
  checkedAccount(uid);
  return rpcOutput('group_moments', 'status', { room, id }, publicationSchema);
}

export function readReactions({ uid, room, id }: Access) {
  checkedAccount(uid);
  return rpcOutput('group_moments', 'reactions', { room, id }, reactionsSchema);
}

export function setMomentReaction({ uid, room, id }: Access, emoji: z.infer<typeof reactionSchema>['emoji'] | null) {
  checkedAccount(uid);
  return rpcOutput('group_moments', 'react', { room, id, emoji }, reactionsSchema);
}

export function refreshMomentRoom(uid: string, room: string) {
  if (useApp.getState().uid === uid) {
    void queryClient.invalidateQueries({ queryKey: [uid, 'chat', { id: room }] });
    void queryClient.invalidateQueries({ queryKey: [uid, 'friend_points'] });
    void queryClient.invalidateQueries({ queryKey: [uid, 'friend_group_conversation', room] });
  }
}

async function credentials({ uid, room, id }: Access, action: 'upload' | 'read' | 'delete' | 'discard', mission?: string | null) {
  checkedAccount(uid);
  const { data } = await supabase.auth.getSession();
  checkedAccount(uid);
  if (data.session?.user.id !== uid) throw new Error('다시 로그인해 주세요.');
  const params = new URLSearchParams({ action, room, id });
  if (action === 'upload') params.set('consent', 'true');
  if (mission) params.set('mission', mission);
  return {
    url: apiUrl + '/functions/v1/group-moments?' + params,
    headers: { apikey: apiKey, Authorization: 'Bearer ' + data.session.access_token },
  };
}

export class MomentRequestError extends Error {
  constructor(public status: number) {
    super(status === 404 ? '현재 이 그룹에서 사진을 열 수 없어요.'
      : status === 422 ? '사진이나 캡션을 확인해 주세요.'
        : status === 409 ? '사진의 게시 상태를 다시 확인해 주세요.'
          : '연결을 확인한 뒤 다시 시도해 주세요.');
  }
}

export async function postMoment(
  draft: MomentDraft, onProgress: (percent: number) => void, signal: AbortSignal,
) {
  const { url, headers } = await credentials(draft, 'upload', draft.missionId);
  if (signal.aborted) throw new Error('전송이 중단됐어요.');
  if (!draft.consent) throw new Error('사진 공유에 동의해 주세요.');
  const result = await uploadOptimized(draft, url, {
    ...headers, 'Content-Type': 'image/jpeg', 'X-Moment-Caption': encodeURIComponent(draft.caption),
  }, onProgress, signal);
  if (result.status < 200 || result.status >= 300) throw new MomentRequestError(result.status);
  checkedAccount(draft.uid);
  return publicationSchema.parse(JSON.parse(result.body));
}

export async function removeMoment(access: Access, action: 'delete' | 'discard') {
  const { url, headers } = await credentials(access, action);
  const result = await fetch(url, { method: 'POST', headers });
  if (!result.ok) throw new MomentRequestError(result.status);
  checkedAccount(access.uid);
  return publicationSchema.parse(await result.json());
}

export async function fetchMomentImage(access: Access, signal: AbortSignal): Promise<LocalImage> {
  const { url, headers } = await credentials(access, 'read');
  const response = await fetch(url, { method: 'POST', headers, signal });
  if (!response.ok) throw new MomentRequestError(response.status);
  checkedAccount(access.uid);
  if (Platform.OS === 'web') {
    const blob = await response.blob();
    checkedAccount(access.uid);
    const uri = URL.createObjectURL(blob);
    return { uri, bytes: blob.size, release: () => URL.revokeObjectURL(uri) };
  }
  const encoded: string[] = [];
  const bytes = new Uint8Array(await response.arrayBuffer());
  checkedAccount(access.uid);
  for (let offset = 0; offset < bytes.length; offset += 8192) {
    encoded.push(String.fromCharCode(...bytes.subarray(offset, offset + 8192)));
  }
  return { uri: 'data:image/jpeg;base64,' + btoa(encoded.join('')), bytes: bytes.length, release: () => undefined };
}
