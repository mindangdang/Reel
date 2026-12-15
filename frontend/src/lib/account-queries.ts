/**
 * Account-scoped React Query keys always start with the uid. These predicates are
 * the single definition of that convention, so privacy resets and scoped
 * invalidations cannot drift from the keys features actually register.
 */
export function isAccountQueryKey(queryKey: readonly unknown[], uid: string, scopes?: readonly string[]) {
  if (queryKey[0] !== uid) return false;
  return !scopes || scopes.includes(String(queryKey[1]));
}

export function accountQueryPredicate(uid: string, scopes?: readonly string[]) {
  return ({ queryKey }: { queryKey: readonly unknown[] }) => isAccountQueryKey(queryKey, uid, scopes);
}
