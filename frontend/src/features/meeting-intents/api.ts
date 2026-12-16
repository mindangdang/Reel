import { useQuery } from '@tanstack/react-query';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { catalogSchema } from './contract';

export const activityLabels = {
  meet: '가볍게 만나기', food: '밥 먹기', coffee: '커피', fitness: '운동', run: '러닝',
  pc: 'PC방', walk: '산책', movie: '영화', study: '스터디', popup: '전시·팝업', other: '기타 활동',
} as const;

export function useIntentCatalog(uid?: string) {
  return useQuery({ queryKey: [uid, 'intent_catalog'], enabled: Boolean(uid), staleTime: 30000,
    queryFn: () => rpcOutput('intent_catalog', 'list', {}, catalogSchema) });
}
