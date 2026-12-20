import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
assert.deepEqual(require('../frontend/tests/e2e/run.cjs'), ['socialing']);
assert.deepEqual(readdirSync('frontend/tests/e2e').sort(), ['run.cjs', 'socialing-db.mjs', 'socialing-v15.cjs', 'socialing.cjs']);
const fixtures = 'infrastructure/supabase/fixtures';
assert.deepEqual(readdirSync(fixtures), ['demo']);
assert.deepEqual(readdirSync(fixtures + '/demo'), ['socialing.sql']);

const retiredPaths = [
  'frontend/src/app/legacy-friend-discovery.tsx',
  'frontend/src/app/create-group.tsx',
  'infrastructure/supabase/seed.sql',
  'infrastructure/supabase/functions/dev-session/index.ts',
  'scripts/enable-local-fixtures.mjs',
];
for (const path of retiredPaths) assert.ok(!existsSync(path), 'Retired path: ' + path);

const identifiers = /\b(?:socialMode|social_mode|social_preferences|SocialMode|friend_match_batch|meeting_intents?|friend_discovery|friend_group_before_pilot|friend_match_ready_legacy|dev_seed_email|dev_mock_enabled)\b|\b[EI] 모드\b|legacy-friend-discovery|setup:local-fixtures|test:e2e:(?:ai|pilot-web)/;
const paths = ['frontend/src', 'frontend/tests', 'infrastructure/supabase/functions', fixtures, 'backend/app', 'scripts', '.github/workflows', 'ios'];
const files = paths.flatMap((path) => readdirSync(path, { recursive: true, withFileTypes: true })
  .filter((entry) => entry.isFile() && !/\/(?:xcuserdata|DerivedData|\.build|Pods)\//.test(entry.parentPath))
  .map((entry) => entry.parentPath + '/' + entry.name));
const violations = new Set();
for (const file of files) {
  if (!/\.(?:[cm]?[jt]sx?|sql|py|ya?ml|swift|md|plist|pbxproj|xcstrings|xcscheme|json|svg|entitlements|xcconfig|strings)$/.test(file) || !existsSync(file)) continue;
  if (['scripts/check-legacy.mjs', 'frontend/tests/integration/legacy-catalog.sql', 'frontend/tests/integration/legacy-api.sql',
    'frontend/tests/integration/legacy-fixtures.mjs', 'frontend/tests/integration/pre-upgrade-intent.sql'].includes(file)) continue;
  readFileSync(file, 'utf8').split('\n').forEach((line, index) => {
    if (file === 'scripts/test-suites.mjs' && line.trim() === "'public.private_user_data': ['social_mode', 'accepting_invites'],") return;
    if (identifiers.test(line) || /\b(?:discovery_exposure|notify_intent_revision)\b|['"](?:discovery_map|recommendations|create_group|needsConsent)['"]/.test(line)) {
      violations.add(`${file}:${index + 1}`);
    }
  });
}
assert.ok(files.some((file) => file.startsWith('ios/') && file.endsWith('.swift')), 'iOS legacy scan path missing');
assert.deepEqual([...violations], [], 'Retired code or contract');
assert.match(readFileSync('infrastructure/supabase/config.toml', 'utf8'), /^\[db\.seed\]\s+enabled = false$/m);
console.log('PASS retired paths and contracts, one E2E, one demo fixture.');
