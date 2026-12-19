import browser from '../frontend/tests/e2e/run.cjs';

const integration = 'frontend/tests/integration/';
const database = {
  'test-stack-isolation': [integration + 'test-stack-isolation.mjs'],
  'friend-groups': [integration + 'friend-groups.mjs'],
  'v15-rounds': [integration + 'v15-rounds.mjs'],
  'v16-moments': [integration + 'v16-moments.mjs'],
  'v16-notifications': [integration + 'v16-notifications.mjs'],
  'v174-messaging': [integration + 'v174-messaging.mjs'],
  'v174-push': [integration + 'v174-push.mjs'],
  'v174-native': [integration + 'v174-native.mjs'],
  'native-product-journey': ['ios/tests/native-product-journey.mjs', '--api'],
  'push-lifecycle': [integration + 'push-lifecycle.mjs'],
  'v15-commitments': integration + 'v15-commitments.sql',
  'team-onboarding': [integration + 'team-onboarding.mjs'],
  'socialing-team': [integration + 'friend-groups.mjs', 'socialing-team'],
  socialing: [integration + 'friend-groups.mjs', 'socialing'],
  'pilot-readiness': [integration + 'pilot-readiness.mjs'],
  'release-security': [integration + 'release-security.mjs'],
  'group-commitment': [integration + 'friend-groups.mjs', 'commitment'],
  'friend-group-conversation': [integration + 'friend-groups.mjs', 'conversation'],
  'social-groups': ['--test', '--test-force-exit', integration + 'social-groups.test.mjs'],
  'meeting-proposals': [integration + 'meeting-proposals.mjs'],
  'program-enrollment': [integration + 'program-enrollment.mjs'],
  'supplier-direct-meetings': [integration + 'supplier-programs.mjs'],
  'joint-enrollment': [integration + 'supplier-programs.mjs', 'joint-business'],
  'activity-connections': [integration + 'supplier-programs.mjs', 'activity-connections'],
  'community-quality': [integration + 'supplier-programs.mjs', 'community-quality'],
  'group-program-recall': [integration + 'supplier-programs.mjs', 'group-program-recall'],
};
const benchmarks = {
  'native-api': [integration + 'v174-api-benchmark.mjs'],
  'v15-rounds': [integration + 'v15-rounds.mjs', '--benchmark'],
  socialing: [integration + 'friend-groups.mjs', 'benchmark-socialing'],
  proposals: [integration + 'meeting-proposals.mjs', 'benchmark'],
  programs: [integration + 'program-enrollment.mjs', 'benchmark'],
  suppliers: [integration + 'supplier-programs.mjs', 'benchmark'],
  'suppliers-scaled': [integration + 'supplier-programs.mjs', 'benchmark-scaled'],
  'community-pods': [integration + 'supplier-programs.mjs', 'community-pods-benchmark'],
  'people-search': [integration + 'supplier-programs.mjs', 'benchmark-search'],
};
export const configurations = { database, e2e: Object.fromEntries(browser.map((name) =>
  [name, ['frontend/tests/e2e/run.cjs', name]])), benchmark: benchmarks,
  native: { integration: ['ios/tests/native-integration.mjs'] } };

export const cutoffs = [
  ['v10', '202612090078'], ['v11', '202612090081'], ['v11.1', '202612090086'],
  ['v11.2', '202612100087'], ['v11.3', '202612100091'], ['v12', '202612100097'], ['v12.1', '202612100102'], ['v12.2', '202612110104'], ['v12.3', '202612110108'],
  ['v13.0', '202612120113'], ['v13.1', '202612130119'], ['v13.2', '202612130123'], ['v13.2.1', '202612130126'], ['v14.0', '202612140132'],
  ['v15.0', '202612150139'], ['v16.0', '202612150144'], ['v16.1', '202612150145'],
  ['v17.0', '202612160151'], ['v17.3', '202612170174'],
];

const shardCounts = { database: 3, upgrade: 2 };
// Ubuntu main baseline, seconds per suite including reset. New suites use the
// median (19s); history cutoffs clustered at 15–16s and have equal weights.
const databaseSeconds = {
  'test-stack-isolation': 6, 'friend-groups': 19, 'v15-rounds': 18, 'v16-moments': 33,
  'v16-notifications': 17, 'v15-commitments': 16, 'team-onboarding': 14,
  'socialing-team': 24, socialing: 27, 'pilot-readiness': 13, 'release-security': 12,
  'group-commitment': 53, 'friend-group-conversation': 21, 'social-groups': 35,
  'meeting-proposals': 18, 'program-enrollment': 17, 'supplier-direct-meetings': 20,
  'joint-enrollment': 16, 'activity-connections': 20, 'community-quality': 27,
};

export function availableNames(kind) {
  return kind === 'upgrade' ? cutoffs.map(([label]) => label) : Object.keys(configurations[kind] ?? {});
}

export function selectNames(kind, input, { requireTargets = false } = {}) {
  const available = availableNames(kind);
  if (!available.length) throw new Error('Unknown test category.');
  if (!input.length && requireTargets) throw new Error('Choose at least one target: ' + available.join(', '));
  if (input.some((name) => !available.includes(name))) throw new Error('Choose from: ' + available.join(', '));
  return input.length ? [...new Set(input)] : available;
}

export function partition(names, count, weights = {}) {
  if (!Number.isSafeInteger(count) || count < 1 || count > names.length || new Set(names).size !== names.length) {
    throw new Error('Invalid shard count, empty shard, or duplicate catalog entry.');
  }
  const weight = (name) => Object.hasOwn(weights, name) ? weights[name] : 19;
  const shards = Array.from({ length: count }, () => ({ names: [], seconds: 0 }));
  for (const name of [...names].sort((first, second) => weight(second) - weight(first))) {
    const shard = shards.reduce((lightest, current) => current.seconds < lightest.seconds ? current : lightest);
    shard.names.push(name);
    shard.seconds += weight(name);
  }
  // Keep the catalog order within a shard, including the DB isolation check.
  return shards.map((shard) => names.filter((name) => shard.names.includes(name)));
}

function shardsFor(kind) {
  if (!Object.hasOwn(shardCounts, kind)) throw new Error('Sharding supports database and upgrade only.');
  return partition(availableNames(kind), shardCounts[kind], kind === 'database' ? databaseSeconds : {});
}

export function shardNames(kind, index) {
  const shards = shardsFor(kind);
  if (!/^[1-9][0-9]*$/.test(index) || !shards[Number(index) - 1]) throw new Error('Invalid shard index.');
  return shards[Number(index) - 1];
}

export function databaseMatrices() {
  return Object.fromEntries(Object.keys(shardCounts).map((kind) =>
    [kind, { shard: shardsFor(kind).map((_, index) => index + 1) }]));
}
