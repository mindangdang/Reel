import { z } from 'zod';
import { intentTimezone } from '@/features/meeting-intents/contract';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient, useApp } from '@/lib/api';
import type { SituationCard } from './contract';

const result = z.object({ ok: z.literal(true) });
type Target = Pick<SituationCard, 'id' | 'kind'>;
export type TrackSource = 'impression' | 'representative' | 'recommended' | 'favorite' | 'frequent' | 'recent' | 'search' | 'picker' | 'friend_search';

/** Only catalog IDs and a fixed source leave the device. Custom search input never does. */
export function recordSituation(uid: string, source: TrackSource, target?: Target) {
  if (uid !== useApp.getState().uid) return;
  void rpcOutput('situation_home', 'record', { source, id: target?.id, kind: target?.kind, timezone: intentTimezone() }, result)
    .then(() => {
      if (target && source !== 'impression' && source !== 'friend_search' && uid === useApp.getState().uid) {
        return queryClient.invalidateQueries({ queryKey: [uid, 'situation_home'] });
      }
    }).catch(() => {});
}
