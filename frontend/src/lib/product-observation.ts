import { supabase } from '@/infrastructure/supabase/client';

// Fire-and-forget pilot telemetry: deliberately bypasses rpcCall so observation
// failures never surface to users or pollute transport/contract error reporting.

export function observeDiscoverySearch() {
  void supabase.rpc('product_observation', { action: 'search' }).then(() => undefined, () => undefined);
}

export function observeProgramDetail(cohort: string, shared: boolean) {
  void supabase.rpc('product_observation', { action: 'detail', body: { cohort, source: shared ? 'share' : 'browse' } })
    .then(() => undefined, () => undefined);
}

const socialSources = ['home', 'group_member', 'group_chat', 'private_chat', 'friend_list', 'activity_detail', 'activity_completed'] as const;
export type SocialSource = typeof socialSources[number];

export function socialSource(value: unknown): SocialSource | undefined {
  return socialSources.find((source) => source === value);
}

export function observeSocialEngagement(action: 'interest_composer_opened' | 'joint_composer_opened' | 'post_activity_action_selected',
  source: SocialSource, choice?: 'interest' | 'joint' | 'next', entry?: 'person' | 'activity', id?: string) {
  void supabase.rpc('product_observation', { action, body: { source, choice, entry, id } }).then(() => undefined, () => undefined);
}

export function observeInterestReceived(id: string) {
  void supabase.rpc('product_observation', { action: 'interest_received', body: { id } })
    .then(() => undefined, () => undefined);
}
