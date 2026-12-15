import { z } from 'zod';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { routeState } from './route-contract';

export function refreshInvite(groupId: string) {
  return rpcOutput('invite_readiness', 'refresh', { groupId }, z.object({ state: routeState }));
}
