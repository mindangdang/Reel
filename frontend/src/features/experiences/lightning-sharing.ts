import { useMutation, useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { queryClient } from '@/lib/api';
import { rpcCall } from '@/infrastructure/supabase/rpc';

async function lightningSharing(id: string, share?: boolean) {
  return rpcCall('group_journey_lightning', { mid: id, share }, z.boolean(),
    { fallback: '기록 공유 상태를 확인하지 못했어요.', serverMessage: true });
}

export function useLightningSharing(uid: string, id: string, enabled: boolean) {
  const key = [uid, 'lightning_journey', id];
  const status = useQuery({ queryKey: key, queryFn: () => lightningSharing(id), enabled });
  const change = useMutation({
    mutationFn: (share: boolean) => lightningSharing(id, share),
    onSuccess: (shared) => {
      queryClient.setQueryData(key, shared);
      void queryClient.invalidateQueries({ queryKey: [uid, 'group_experience'] });
    },
  });
  return { status, change };
}
