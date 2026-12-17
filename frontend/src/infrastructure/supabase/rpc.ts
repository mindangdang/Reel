import type { z } from 'zod';
import { supabase } from './client';
import type { Database } from './database.types';
import type { RpcBody } from './contracts';
import { reportBrowserFailure } from '@/lib/monitoring';

export type JsonRpc = 'app_query' | 'app_command' | 'experience_catalog' | 'experience_catalog_write'
  | 'group_recruitment' | 'universal_intent' | 'intent_catalog' | 'lightning_read' | 'lightning_write' | 'transit_consent'
  | 'contact_privacy' | 'discovery_preferences' | 'invite_readiness' | 'social_profile' | 'social_story'
  | 'situation_home' | 'v7_discovery' | 'v7_proposal' | 'v7_relationship' | 'v7_market'
  | 'social_pods' | 'experience_connections' | 'activity_demand' | 'experience_follow' | 'activity_connections' | 'discovery_preview' | 'joint_experience' | 'partner_business'
  | 'group_moments' | 'group_notification_preferences' | 'v15_team_onboarding' | 'socialing' | 'socialing_partner_chat' | 'socialing_hold' | 'socialing_plan' | 'socialing_feedback' | 'socialing_activity_credit' | 'socialing_missions' | 'socialing_shares' | 'socialing_benefits' | 'friend_group' | 'friend_group_conversation' | 'friend_commitment' | 'friend_points' | 'friend_activity' | 'friend_program' | 'program_exchange' | 'v82_people' | 'experience_partner' | 'experience_query' | 'experience_command' | 'group_experience_read' | 'group_experience_write' | 'content_operation' | 'content_operation_write' | 'pilot_access' | 'pilot_operations' | 'my_activity_facts';

/**
 * Single validated RPC path. JsonRpc functions take {action, body}; the few
 * typed-argument functions go through rpcCall with the same transport/contract
 * reporting and zod validation instead of open-coding supabase.rpc per feature.
 */
type Functions = Database['public']['Functions'];

export async function rpcCall<Name extends keyof Functions, Schema extends z.ZodType>(
  rpc: Name, args: Functions[Name]['Args'], schema: Schema,
  options?: { fallback?: string; serverMessage?: boolean; signal?: AbortSignal },
): Promise<z.output<Schema>> {
  const request = supabase.rpc(rpc, args);
  const { data, error, status } = await (options?.signal ? request.abortSignal(options.signal) : request);
  if (error && (status === 0 || status >= 500)) reportBrowserFailure('rpc_transport');
  if (error) {
    // Keep the Postgres code on the error so callers can distinguish a
    // permanent server rejection (P0001) from a transient transport failure.
    const failure = new Error(options?.serverMessage && error.code === 'P0001'
      ? error.message : options?.fallback ?? '연결 상태를 확인한 뒤 다시 시도해 주세요.') as Error & { code?: string };
    failure.code = error.code;
    throw failure;
  }
  const parsed = schema.safeParse(data);
  if (!parsed.success) {
    reportBrowserFailure('rpc_contract');
    throw new Error('최신 정보를 읽지 못했어요. 잠시 후 다시 시도해 주세요.');
  }
  return parsed.data;
}

export function rpcOutput<Schema extends z.ZodType>(
  rpc: JsonRpc, action: string, body: RpcBody, schema: Schema,
): Promise<z.output<Schema>> {
  return rpcCall(rpc, { action, body }, schema, { serverMessage: true });
}
