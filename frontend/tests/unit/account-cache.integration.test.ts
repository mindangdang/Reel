import { afterEach, describe, expect, it } from '@jest/globals';
import { QueryClient } from '@tanstack/react-query';
import { accountQueryPredicate } from '@/lib/account-queries';

/**
 * Integration coverage for the uid-prefix cache convention against a real
 * QueryClient: the same predicate lib/api.ts passes to invalidateQueries /
 * resetQueries, plus the clear() observeSession performs on account switch.
 */
const clients: QueryClient[] = [];
afterEach(() => { for (const client of clients.splice(0)) client.clear(); });

function seededClient() {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false, gcTime: 0 } } });
  clients.push(client);
  client.setQueryData(['u1', 'chat', { id: 'g1' }], { secret: 'u1-chat' });
  client.setQueryData(['u1', 'friend_points'], { secret: 'u1-points' });
  client.setQueryData(['u2', 'chat', { id: 'g1' }], { secret: 'u2-chat' });
  client.setQueryData(['v7_market', 'catalog'], { public: true });
  client.setQueryData(['socialing-invite', 'token'], { invite: true });
  return client;
}

describe('account cache isolation (QueryClient)', () => {
  it('resets every query of one account and keeps other accounts and public queries', async () => {
    const client = seededClient();
    await client.resetQueries({ predicate: accountQueryPredicate('u1') });
    expect(client.getQueryData(['u1', 'chat', { id: 'g1' }])).toBeUndefined();
    expect(client.getQueryData(['u1', 'friend_points'])).toBeUndefined();
    expect(client.getQueryData(['u2', 'chat', { id: 'g1' }])).toEqual({ secret: 'u2-chat' });
    expect(client.getQueryData(['v7_market', 'catalog'])).toEqual({ public: true });
    expect(client.getQueryData(['socialing-invite', 'token'])).toEqual({ invite: true });
  });

  it('invalidates only the named scopes of the account', async () => {
    const client = seededClient();
    await client.invalidateQueries({ predicate: accountQueryPredicate('u1', ['chat']) });
    expect(client.getQueryState(['u1', 'chat', { id: 'g1' }])?.isInvalidated).toBe(true);
    expect(client.getQueryState(['u1', 'friend_points'])?.isInvalidated).toBe(false);
    expect(client.getQueryState(['u2', 'chat', { id: 'g1' }])?.isInvalidated).toBe(false);
  });

  it('privacy reset after block/withdrawal leaves no account data behind', async () => {
    const client = seededClient();
    client.setQueryData(['u1', 'social_profile'], { name: 'private' });
    client.setQueryData(['u1', 'group_moments', 'g1'], { photos: ['p1'] });
    await client.resetQueries({ predicate: accountQueryPredicate('u1') });
    const remaining = client.getQueryCache().getAll()
      .filter((query) => query.queryKey[0] === 'u1' && query.state.data !== undefined);
    expect(remaining).toEqual([]);
  });

  it('account switch clear() drops the previous account entirely', () => {
    const client = seededClient();
    client.clear();
    expect(client.getQueryCache().getAll()).toEqual([]);
  });

  it('a late response for the previous account does not repopulate after clear', async () => {
    const client = new QueryClient({ defaultOptions: { queries: { retry: false, gcTime: 0 } } });
    clients.push(client);
    let resolveFetch: (value: { secret: string }) => void = () => undefined;
    const pending = client.fetchQuery({
      queryKey: ['u1', 'chat'],
      queryFn: () => new Promise<{ secret: string }>((resolve) => { resolveFetch = resolve; }),
    });
    client.clear();
    resolveFetch({ secret: 'late-u1' });
    await pending.catch(() => undefined);
    expect(client.getQueryData(['u1', 'chat'])).toBeUndefined();
  });

  it('reset during an in-flight fetch does not keep the stale result', async () => {
    const client = new QueryClient({ defaultOptions: { queries: { retry: false, gcTime: 0 } } });
    clients.push(client);
    let resolveFetch: (value: { secret: string }) => void = () => undefined;
    const pending = client.fetchQuery({
      queryKey: ['u1', 'chat'],
      queryFn: () => new Promise<{ secret: string }>((resolve) => { resolveFetch = resolve; }),
    });
    await client.cancelQueries({ predicate: accountQueryPredicate('u1') });
    await client.resetQueries({ predicate: accountQueryPredicate('u1') });
    resolveFetch({ secret: 'stale' });
    await pending.catch(() => undefined);
    expect(client.getQueryData(['u1', 'chat'])).toBeUndefined();
  });
});
