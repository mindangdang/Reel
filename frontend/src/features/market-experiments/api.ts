import { useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { queryClient, useApp } from '@/lib/api';
import { configured } from '@/lib/config';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import type { RpcBody } from '@/infrastructure/supabase/contracts';
import { marketCohort, marketOps } from './contract';

type MarketAction = 'cohort' | 'track'
  | 'ops_access' | 'ops_catalog' | 'ops_campaign' | 'ops_supply' | 'ops_unlist' | 'ops_review' | 'ops_experiment';
type Observation = 'people_browsed' | 'activities_browsed' | 'opportunity_viewed' | 'proposal_viewed';

function marketRpc<Schema extends z.ZodType>(action: MarketAction, body: RpcBody, schema: Schema) {
  return rpcOutput('v7_market', action, body, schema);
}

const trackedObservations = new Map<Observation, string>();
export async function trackMarketEvent(event: Observation) {
  const uid = useApp.getState().uid;
  if (!configured || !uid) return;
  const cohort = await queryClient.fetchQuery({ queryKey: [uid, 'v7_market', 'cohort'],
    staleTime: 5 * 60_000, queryFn: () => marketRpc('cohort', {}, marketCohort) }).catch(() => null);
  if (!cohort) return;
  const key = `${uid}:${new Date().toISOString().slice(0, 10)}`;
  if (trackedObservations.get(event) === key) return;
  trackedObservations.set(event, key);
  void marketRpc('track', { event }, z.null()).catch(() => {
    if (trackedObservations.get(event) === key) trackedObservations.delete(event);
  });
}

export function useMarketOps() {
  const uid = useApp((state) => state.uid);
  const access = useQuery({ queryKey: [uid, 'v7_market', 'ops_access'], enabled: Boolean(uid),
    queryFn: () => marketRpc('ops_access', {}, z.boolean()) });
  const dashboard = useQuery({ queryKey: [uid, 'v7_market', 'ops'], enabled: access.data === true,
    queryFn: () => marketRpc('ops_catalog', {}, marketOps) });
  return { access, dashboard };
}

export async function updateMarketOps(action: Extract<MarketAction, `ops_${string}`>, body: RpcBody) {
  const uid = useApp.getState().uid;
  await marketRpc(action, body, z.boolean());
  await queryClient.invalidateQueries({ queryKey: [uid, 'v7_market', 'ops'] });
}
