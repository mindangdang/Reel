import { describe, expect, it } from '@jest/globals';
import { accountQueryPredicate, isAccountQueryKey } from '@/lib/account-queries';

describe('account query keys', () => {
  it('matches every scope for the account when no scopes are named', () => {
    expect(isAccountQueryKey(['u1', 'chat', { id: 'g1' }], 'u1')).toBe(true);
    expect(isAccountQueryKey(['u1', 'socialing-round'], 'u1')).toBe(true);
    expect(isAccountQueryKey(['u1'], 'u1')).toBe(true);
  });

  it('never matches another account or a public key', () => {
    expect(isAccountQueryKey(['u2', 'chat'], 'u1')).toBe(false);
    expect(isAccountQueryKey(['v7_market', 'catalog'], 'u1')).toBe(false);
    expect(isAccountQueryKey([], 'u1')).toBe(false);
  });

  it('restricts to named scopes when provided', () => {
    const predicate = accountQueryPredicate('u1', ['chat', 'groups']);
    expect(predicate({ queryKey: ['u1', 'chat', { id: 'g1' }] })).toBe(true);
    expect(predicate({ queryKey: ['u1', 'friend_points'] })).toBe(false);
    expect(predicate({ queryKey: ['u1'] })).toBe(false);
  });
});
