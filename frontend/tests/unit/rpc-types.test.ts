import { describe, expect, it } from '@jest/globals';
import { z } from 'zod';
// Type-only import: importing rpc.ts at runtime pulls in the Supabase client
// and AsyncStorage, which jest cannot load. The declared const below carries
// the real signature for compile-time checking only.
declare const rpcCall: typeof import('@/infrastructure/supabase/rpc').rpcCall;

/**
 * Compile-time acceptance for rpcCall argument typing. The invalid calls are
 * inside a never-invoked function: typecheck must reject each of them
 * (@ts-expect-error fails the build if a line stops being an error), while
 * the valid overload-shaped calls must compile.
 */
function typeLevelChecks() {
  // Valid: exact Args of the lease-aware overloads that survived migration 145.
  void rpcCall('store_kakao_route',
    { a: 'a', b: 'b', ar: 'ar', br: 'br', travel_minutes: 10, outcome: 'ok', lease_id: 'lease' },
    z.unknown());
  void rpcCall('kakao_route_current',
    { a: 'a', b: 'b', ar: 'ar', br: 'br', lease_id: 'lease' }, z.unknown());
  void rpcCall('activity_card_facts', { ids: ['x'] }, z.unknown());

  // @ts-expect-error unknown RPC name (store_route was dropped in migration 145)
  void rpcCall('store_route', {}, z.unknown());
  // @ts-expect-error missing required lease_id (pre-145 overload shape)
  void rpcCall('kakao_route_current', { a: 'a', b: 'b', ar: 'ar', br: 'br' }, z.unknown());
  // @ts-expect-error wrong argument name
  void rpcCall('activity_card_facts', { id: ['x'] }, z.unknown());
  // @ts-expect-error wrong argument type
  void rpcCall('activity_card_facts', { ids: 'x' }, z.unknown());
  // @ts-expect-error missing required argument
  void rpcCall('activity_card_facts', {}, z.unknown());
}

describe('rpcCall argument typing', () => {
  it('is enforced at compile time (see typeLevelChecks)', () => {
    expect(typeof typeLevelChecks).toBe('function');
  });
});
