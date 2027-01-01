import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import {
  assertBaseCurrent,
  expectedJobsForGate,
  fastPlan,
  isAdditiveMigration,
  isDocumentationOnly,
  isDocumentationPath,
  isPlannerCoreOnly,
  plannedJobsPassed,
  resolveTestMerge,
  runCommands,
  scopeFor,
  scopeForPullRequest,
  testedBaseSha,
  validatePlanOutputs,
} from './ci-checks.mjs';
import { availableNames, databaseMatrices, partition, shardNames } from './test-suite-catalog.mjs';
import { failureDetails } from './test-suite-report.mjs';

test('Fast CI requires known, explicit targets and deduplicates suites', () => {
  assert.deepEqual(fastPlan('database', ' social-groups, v15-rounds social-groups\n').names,
    ['social-groups', 'v15-rounds']);
  assert.deepEqual(fastPlan('upgrade', 'v10 v16.1').names, ['v10', 'v16.1']);
  assert.deepEqual(fastPlan('e2e', 'socialing').names, ['socialing']);
  for (const kind of ['database', 'upgrade', 'e2e']) {
    assert.throws(() => fastPlan(kind, '  , '), /at least one/);
    assert.throws(() => fastPlan(kind, 'unregistered-suite'), /Choose from/);
  }
  for (const kind of ['docs', 'static', 'web-security', 'legacy', 'ai-gateway']) {
    assert.ok(fastPlan(kind, '').commands.length);
    assert.throws(() => fastPlan(kind, 'socialing'), /does not accept/);
  }
  assert.throws(() => fastPlan('upgrade', 'v999.9'), /Choose from/);
  assert.throws(() => fastPlan('toString'), /Unknown/);
});

test('Fast CI passes fixed arguments without a shell and propagates the first failed exit', () => {
  for (const target of ['social-groups --list', 'social-groups;pwd', '$(id)', '--shard 1', 'social-groups\n--help']) {
    assert.throws(() => fastPlan('database', target), /Choose from/);
  }
  const commands = fastPlan('database', 'social-groups, v15-rounds').commands;
  const execute = (program, args, options) => {
    assert.equal(program, 'npm');
    assert.deepEqual(args, ['run', 'test:db', '--', 'social-groups', 'v15-rounds']);
    assert.equal(options.shell, false);
    return { status: 42 };
  };
  assert.equal(runCommands([...commands, ['never-run']], { execute, output() {}, summary() {} }), 42);
  assert.equal(runCommands(commands, { execute: () => ({ signal: 'SIGTERM' }), output() {}, summary() {} }), 1);
});

test('Full matrices cover each registered suite and upgrade exactly once', () => {
  for (const [kind, matrix] of Object.entries(databaseMatrices())) {
    const names = matrix.shard.flatMap((id) => {
      const shard = shardNames(kind, id);
      assert.ok(shard.length);
      return shard;
    });
    assert.deepEqual(names.sort(), availableNames(kind).sort());
    for (const index of [0, -1, 20, '01', '1.0', '1; true', undefined]) {
      assert.throws(() => shardNames(kind, index), /Invalid shard index/);
    }
  }
  assert.throws(() => shardNames('e2e', 1), /only/);
  const later = ['v10', 'v16.1', 'future-upgrade'];
  assert.deepEqual(partition(later, 2).flat().sort(), [...later].sort());
  assert.throws(() => partition(later, 4), /empty shard/);
  assert.throws(() => partition([...later, 'v10'], 2), /duplicate/);
});

test('PR job plans are additive and unclassified inputs run Full CI', () => {
  const scenarios = [
    ['README.md', [], ['static', 'database_needed', 'e2e', 'ios_app']],
    ['frontend/assets/icon.png', ['static', 'export_native', 'web_security'], ['full', 'e2e', 'ios_app']],
    ['frontend/src/features/socialing/MatchForm.tsx', ['e2e', 'web_security'], ['full', 'ios_app']],
    ['backend/app/llm/service.py', ['ai_gateway'], ['full', 'static', 'e2e', 'ios_app']],
    ['infrastructure/supabase/functions/transit-refresh/index.ts', ['edge', 'database_needed'], ['full', 'upgrade_needed']],
    ['infrastructure/supabase/migrations/202612190175_normalize_regions.sql', ['database_needed', 'upgrade_needed', 'legacy'], ['full']],
    ['AGENTS.md', [], ['static', 'database_needed', 'e2e', 'ios_app']],
    ['ios/docs/sub/guide.md', [], ['static', 'ios_app']],
    ['backend/docs/guide.md', [], ['static', 'ai_gateway']],
    ['ios/Reel/Style.swift', ['ios_app', 'ios_ui', 'ios_release'], ['full', 'static', 'database_needed']],
    ['ios/Reel/Team/TeamFlowView.swift', ['ios_app', 'ios_ui', 'ios_release'], ['full', 'static']],
    ['ios/Reel/Shared/Navigation.swift', ['ios_app', 'ios_ui', 'ios_release'], ['full', 'native_extension']],
    ['ios/Reel/Assets.xcassets/ReelLogo.imageset/logo.png', ['ios_app', 'ios_ui', 'ios_release'], ['full']],
    ['ios/ReelTests/OnboardingModelTests.swift', ['ios_app'], ['full', 'static', 'ios_ui', 'ios_release']],
    // A checker-only change must run the checker against the real
    // Release bundle in the macOS job, not only its unit tests.
    ['scripts/check-release-isolation.mjs', ['static', 'ios_app', 'ios_release'], ['full', 'ios_ui']],
    ['scripts/check-release-isolation.test.mjs', ['static', 'ios_app', 'ios_release'], ['full', 'ios_ui']],
    ['ios/ReelUITests/OnboardingSmokeTests.swift', ['ios_app', 'ios_ui'], ['full', 'static', 'ios_release']],
    ['ios/docs/screenshots/example.jpg', [], ['static', 'ios_app']],
    ['frontend/plugins/reel-communication-notifications/ios/AvatarReference.swift', ['native_extension', 'database_needed'], ['full', 'ios_app']],
    // High-risk iOS product code selects the iOS jobs only: the Swift client
    // makes no server calls, so App checks cannot verify its contracts.
    ...['ios/Reel/Onboarding/FaceStepView.swift', 'ios/Reel/Shared/Gateway.swift',
      'ios/Reel/Auth/AuthService.swift', 'ios/Reel/PaymentView.swift',
      'ios/Reel/Onboarding/ConsentStepView.swift', 'ios/Reel/Onboarding/OnboardingService.swift']
      .map((path) => [path, ['ios_app', 'ios_ui', 'ios_release'],
        ['full', 'static', 'native_extension', 'database_needed']]),
    // App-Full paths no longer drag the macOS jobs along.
    ...['infrastructure/supabase/migrations/202612190175_fix_rls.sql',
      'backend/app/core/settings.py', 'backend/app/intents/schemas.py',
      'infrastructure/supabase/functions/memory-photos/jpeg.ts', 'infrastructure/supabase/functions/_shared/http.ts',
      'infrastructure/supabase/functions/pilot-apple-events/claims.ts',
      'frontend/src/features/ai/config.ts', 'frontend/src/features/example/route-contract.ts',
      'frontend/src/features/example/connections-api.ts', 'frontend/src/features/example/api.ts',
      'frontend/src/features/content-operations/catalogApi.ts', 'frontend/src/features/example/types.ts',
      'frontend/src/features/example/api.tsx', 'frontend/src/app/login.tsx',
      'frontend/src/app/friend-team-invite/[token].tsx', 'frontend/src/app/content-admin.tsx',
      'frontend/src/app/moderation.tsx', 'frontend/src/lib/pilot-payment.ts',
      'scripts/test-suites.mjs']
      .map((path) => [path, ['full', 'audit', 'database_needed', 'upgrade_needed'],
        ['ios_app', 'ios_ui', 'ios_release', 'native_extension']]),
    // Native build inputs are App-Full plus native-extension, never iOS.
    ...['frontend/app.json', 'frontend/app.config.ts', 'package.json', 'package-lock.json',
      'frontend/package.json', 'frontend/package-lock.json', '.github/workflows/checks.yml']
      .map((path) => [path, ['full', 'native_extension', 'database_needed'], ['ios_app', 'ios_release']]),
    // Unclassified paths still select everything, macOS included.
    ...['backend/Dockerfile', 'infrastructure/supabase/config.toml', 'unknown.txt',
      '.github/workflows/new-workflow.yml', 'frontend/eas.json']
      .map((path) => [path, ['full', 'audit', 'database_needed', 'upgrade_needed',
        'native_extension', 'ios_app', 'ios_ui', 'ios_release'], []]),
  ];
  for (const [path, enabled, disabled] of scenarios) {
    const scope = scopeFor([path]);
    for (const key of enabled) assert.equal(scope[key], true, path + ' enables ' + key);
    for (const key of disabled) assert.equal(scope[key], false, path + ' skips ' + key);
  }
  const scopeKeys = ['full', 'static', 'edge', 'audit', 'export_native', 'export_web', 'legacy',
    'ai_gateway', 'native_extension', 'e2e', 'web_security', 'ios_app', 'ios_ui', 'ios_release',
    'database_needed', 'upgrade_needed'];
  const selected = (paths) => scopeKeys.filter((key) => scopeFor(paths)[key]);
  assert.deepEqual(selected(['docs/TESTING.md']), []);
  assert.deepEqual(selected(['frontend/assets/icon.png']), ['static', 'export_native', 'web_security']);
  assert.deepEqual(selected(['frontend/src/features/socialing/MatchForm.tsx']),
    ['static', 'export_native', 'e2e', 'web_security']);
  assert.deepEqual(selected(['backend/app/llm/service.py']), ['ai_gateway']);
  assert.deepEqual(selected(['infrastructure/supabase/functions/transit-refresh/index.ts']),
    ['static', 'edge', 'database_needed']);
  assert.deepEqual(selected(['infrastructure/supabase/migrations/202612190175_normalize_regions.sql']),
    ['static', 'legacy', 'e2e', 'database_needed', 'upgrade_needed']);
  assert.deepEqual(selected(['ios/Reel/Team/TeamFlowView.swift']), ['ios_app', 'ios_ui', 'ios_release']);
  assert.deepEqual(selected(['ios/ReelTests/OnboardingModelTests.swift']), ['ios_app']);
  assert.deepEqual(selected(['ios/ReelUITests/OnboardingSmokeTests.swift']), ['ios_app', 'ios_ui']);
  assert.deepEqual(selected(['frontend/plugins/reel-communication-notifications/ios/AvatarReference.swift']),
    ['static', 'export_native', 'native_extension', 'database_needed']);
  assert.deepEqual(selected(['docs/TESTING.md', 'backend/app/llm/service.py']), ['ai_gateway']);
  assert.deepEqual(selected([
    'infrastructure/supabase/migrations/202612190175_normalize_regions.sql',
    'frontend/src/features/socialing/MatchForm.tsx',
  ]), ['static', 'export_native', 'legacy', 'e2e', 'web_security', 'database_needed', 'upgrade_needed']);
  const multi = scopeFor([
    'frontend/src/features/socialing/MatchForm.tsx',
    'backend/app/llm/service.py',
    'infrastructure/supabase/functions/transit-refresh/index.ts',
    'frontend/plugins/reel-communication-notifications/ios/AvatarReference.swift',
  ]);
  for (const key of ['e2e', 'ai_gateway', 'edge', 'database_needed', 'native_extension']) assert.equal(multi[key], true);
  assert.ok(multi.database.include[0].targets.includes('release-security'));
  assert.ok(multi.database.include[0].targets.includes('push-lifecycle'));
  assert.equal(scopeFor([scenarios[5][0]]).upgrade.include[0].targets, availableNames('upgrade').at(-1));
  assert.equal(scopeFor([]).full, true);
  assert.equal(scopeFor(null).full, true);
});

test('Documentation catalogs and Markdown stay light; config and executable docs do not', () => {
  const scopeKeys = ['full', 'static', 'edge', 'audit', 'export_native', 'export_web', 'legacy',
    'ai_gateway', 'native_extension', 'e2e', 'web_security', 'ios_app', 'ios_ui', 'ios_release',
    'database_needed', 'upgrade_needed'];
  const selected = (paths) => scopeKeys.filter((key) => scopeFor(paths)[key]);
  // Document catalogs under docs/, Markdown anywhere, inert docs assets.
  for (const path of [
    'docs/migration/phase2a/auth/rules.json',
    'docs/migration/phase2a/push/rules.csv',
    'docs/notes.txt',
    'docs/diagram.webp',
    'docs/diagram.gif',
    'docs/screenshot.jpg',
    'docs/screenshot.jpeg',
    'DEVELOPMENT.md',
    'frontend/NOTES.markdown',
    'ios/docs/catalog.json',
    'backend/docs/notes.txt',
    'infrastructure/docs/guide.json',
  ]) {
    assert.equal(isDocumentationPath(path), true, path);
    assert.deepEqual(selected([path]), [], path);
  }
  assert.deepEqual(selected([
    'docs/migration/phase2a/auth/rules.json',
    'docs/migration/phase2a/auth/README.md',
    'DEVELOPMENT.md',
  ]), []);
  // Executable or query files under docs/ are code, not documentation.
  for (const path of [
    'docs/migration/phase2a/db-graph/tools/replay.mjs',
    'docs/migration/phase2a/db-graph/tools/build.py',
    'docs/migration/phase2a/db-graph/tools/catalog.sql',
    'docs/tool.sh',
    'docs/tool.ts',
  ]) {
    assert.equal(isDocumentationPath(path), false, path);
    assert.equal(scopeFor([path]).full, true, path);
  }
  // JSON outside docs/ is configuration or an asset catalog, never a document.
  for (const path of ['frontend/app.json', 'frontend/eas.json', 'scripts/quality-baseline.json']) {
    assert.equal(isDocumentationPath(path), false, path);
  }
  assert.equal(scopeFor(['frontend/app.json']).full, true);
  assert.equal(scopeFor(['frontend/eas.json']).full, true);
  // The quality ratchet baseline is consumed by the static suite only.
  assert.deepEqual(selected(['scripts/quality-baseline.json']), ['static']);
  // Editor settings are inert even though they are not documentation.
  assert.equal(isDocumentationPath('.vscode/settings.json'), false);
  assert.deepEqual(selected(['.vscode/settings.json']), []);
  assert.deepEqual(
    selected(['ios/Reel/Assets.xcassets/AppIcon.appiconset/Contents.json']),
    ['ios_app', 'ios_ui', 'ios_release'],
  );
  // .github meta Markdown is not documentation, but it executes nothing, so
  // it is inert. Workflow YAML is never inert (covered by the plan tests).
  for (const path of ['.github/PULL_REQUEST_TEMPLATE.md', '.github/workflows/README.md']) {
    assert.equal(isDocumentationPath(path), false, path);
    assert.deepEqual(selected([path]), [], path);
  }
  // Mixing documentation with code keeps the code classification exactly.
  assert.deepEqual(selected(['docs/rules.json', 'backend/app/llm/service.py']), ['ai_gateway']);
  assert.deepEqual(selected(['DEVELOPMENT.md', 'frontend/src/features/socialing/MatchForm.tsx']),
    ['static', 'export_native', 'e2e', 'web_security']);
  assert.equal(scopeFor(['docs/rules.json', 'unknown.txt']).full, true);
  assert.equal(isDocumentationOnly([]), false);
  assert.equal(isDocumentationOnly(null), false);
  assert.equal(isDocumentationOnly(['docs/rules.json', 'frontend/app.json']), false);
});

test('macOS jobs, scripts allowlist, .github split, inert and test-only paths stay narrow', () => {
  const scopeKeys = ['full', 'static', 'edge', 'audit', 'export_native', 'export_web', 'legacy',
    'ai_gateway', 'native_extension', 'e2e', 'web_security', 'ios_app', 'ios_ui', 'ios_release',
    'database_needed', 'upgrade_needed'];
  const selected = (paths) => scopeKeys.filter((key) => scopeFor(paths)[key]);
  const appFull = ['full', 'static', 'edge', 'audit', 'export_native', 'export_web', 'legacy',
    'ai_gateway', 'e2e', 'web_security', 'database_needed', 'upgrade_needed'];
  // S1: App-Full without macOS; iOS workflow selects iOS only. The planner
  // itself is covered by the planner-core-only test below.
  assert.deepEqual(selected(['scripts/test-suites.mjs']), appFull);
  assert.deepEqual(selected(['.github/workflows/ios-app.yml']), ['ios_app', 'ios_ui', 'ios_release']);
  assert.deepEqual(selected(['.github/workflows/checks.yml']),
    ['full', 'static', 'edge', 'audit', 'export_native', 'export_web', 'legacy', 'ai_gateway',
      'native_extension', 'e2e', 'web_security', 'database_needed', 'upgrade_needed']);
  assert.deepEqual(selected(['.github/workflows/fast-checks.yml']), ['static']);
  // Non-PR / unusable diff selects everything including macOS.
  assert.deepEqual(selected(null),
    ['full', 'static', 'edge', 'audit', 'export_native', 'export_web', 'legacy', 'ai_gateway',
      'native_extension', 'e2e', 'web_security', 'ios_app', 'ios_ui', 'ios_release',
      'database_needed', 'upgrade_needed']);
  assert.deepEqual(selected([]), selected(null));
  // S2: scripts allowlist by verified consumer.
  for (const path of ['scripts/check-legacy.mjs', 'scripts/check-imports.mjs', 'scripts/check-quality.mjs',
    'scripts/check-design.mjs', 'scripts/check-native-text.mjs', 'scripts/demo-lock.mjs',
    'scripts/demo-lock.test.mjs', 'scripts/app-links.test.mjs', 'scripts/build-pilot-web.test.mjs',
    'scripts/check-quality.test.mjs']) {
    assert.deepEqual(selected([path]), ['static'], path);
  }
  assert.deepEqual(selected(['scripts/cleanup-legacy.mjs']), ['static', 'legacy']);
  assert.deepEqual(selected(['scripts/legacy-fixture-plan.sql']), ['static', 'legacy']);
  assert.deepEqual(selected(['scripts/build-pilot-web.mjs']), ['static', 'web_security']);
  assert.deepEqual(selected(['scripts/app-links.mjs']), ['static', 'web_security']);
  for (const path of ['scripts/demo.mjs', 'scripts/dev.mjs', 'scripts/test-preflight.mjs',
    'scripts/audit-db-functions.mjs', 'scripts/inventory-local-fixtures.mjs',
    'scripts/simulate-v16-credit.mjs']) {
    assert.deepEqual(selected([path]), [], path);
  }
  // Unregistered scripts, including future check-*.mjs not yet wired into
  // the static suite, keep the App-Full fallback without macOS.
  assert.deepEqual(selected(['scripts/new-tool.mjs']), appFull);
  assert.deepEqual(selected(['scripts/check-new-thing.mjs']), appFull);
  assert.deepEqual(selected(['scripts/nested/tool.mjs']), appFull);
  // S3: inert meta paths; real env files stay App-Full.
  for (const path of ['.github/CODEOWNERS', '.github/ISSUE_TEMPLATE/bug.md', '.gitignore',
    'frontend/.gitignore', '.vscode/extensions.json', '.env.example', 'frontend/.env.example']) {
    assert.deepEqual(selected([path]), [], path);
  }
  assert.equal(scopeFor(['.github/actions/setup/action.yml']).ios_app, true);
  assert.equal(scopeFor(['.github/actions/setup/action.yml']).full, true);
  assert.deepEqual(selected(['.env']), appFull);
  assert.deepEqual(selected(['.env.local']), appFull);
  assert.equal(scopeFor(['frontend/.env.production']).full, true);
  assert.equal(scopeFor(['frontend/.env.production']).ios_app, true);
  // S4: high-risk words in test-only files select their one suite.
  assert.deepEqual(selected(['frontend/tests/unit/auth-config.test.ts']), ['static']);
  assert.deepEqual(selected(['frontend/tests/component/payment-form.test.tsx']), ['static']);
  assert.deepEqual(selected(['backend/tests/test_privacy.py']), ['ai_gateway']);
  assert.deepEqual(selected(['infrastructure/supabase/functions/pilot-payments/webhook.test.ts']),
    ['static', 'edge', 'database_needed']);
  assert.deepEqual(selected(['infrastructure/supabase/functions/_shared/push-delivery.test.ts']),
    ['static', 'edge', 'database_needed']);
  assert.deepEqual(selected(['infrastructure/supabase/functions/push-dispatch/token.test.ts']),
    ['static', 'edge', 'database_needed']);
  // Integration tests, fixtures and product code keep existing selection.
  assert.equal(scopeFor(['frontend/tests/integration/webhook.test.mjs']).full, true);
  assert.equal(scopeFor(['frontend/tests/integration/auth-fixture.json']).full, true);
  assert.equal(scopeFor(['frontend/src/app/login.tsx']).full, true);
  assert.equal(scopeFor(['backend/app/privacy.py']).full, true);
  assert.equal(scopeFor(['infrastructure/supabase/functions/pilot-payments/index.ts']).full, true);
  // Additive mixing: iOS-only plus App-selective stays selective.
  assert.deepEqual(selected(['ios/Reel/Auth/AuthService.swift', 'backend/app/llm/service.py']),
    ['ai_gateway', 'ios_app', 'ios_ui', 'ios_release']);
});

test('Planner-core-only diffs skip browser E2E and keep every other check', () => {
  const scopeKeys = ['full', 'static', 'edge', 'audit', 'export_native', 'export_web', 'legacy',
    'ai_gateway', 'native_extension', 'e2e', 'web_security', 'ios_app', 'ios_ui', 'ios_release',
    'database_needed', 'upgrade_needed'];
  const selected = (paths) => scopeKeys.filter((key) => scopeFor(paths)[key]);
  // Every App check except browser E2E, plus both database matrices.
  // `full` stays false so the plan contract keeps meaning a full plan
  // selects browser E2E too.
  const plannerOnly = ['static', 'edge', 'audit', 'export_native', 'export_web', 'legacy',
    'ai_gateway', 'web_security', 'database_needed', 'upgrade_needed'];
  for (const paths of [
    ['scripts/ci-checks.mjs'],
    ['scripts/ci-checks.test.mjs'],
    ['scripts/ci-checks.mjs', 'scripts/ci-checks.test.mjs'],
    ['scripts/ci-checks.mjs', 'docs/TESTING.md'],
    ['scripts/ci-checks.test.mjs', 'docs/migration/phase2a/auth/rules.json', '.gitignore'],
    ['scripts/ci-checks.mjs', '.github/CODEOWNERS', 'scripts/demo.mjs'],
  ]) {
    assert.equal(isPlannerCoreOnly(paths), true, paths.join(','));
    assert.deepEqual(selected(paths), plannerOnly, paths.join(','));
    const scope = scopeFor(paths);
    assert.equal(scope.e2e, false, paths.join(','));
    assert.equal(scope.web_security, true, paths.join(','));
    assert.deepEqual(scope.database, databaseMatrices().database, paths.join(','));
    assert.deepEqual(scope.upgrade, databaseMatrices().upgrade, paths.join(','));
  }
  // Anything beyond the planner, its tests and inert paths keeps the
  // App-Full fallback with browser E2E, macOS included where it already was.
  for (const paths of [
    ['scripts/ci-checks.mjs', 'frontend/src/features/socialing/MatchForm.tsx'],
    ['scripts/ci-checks.mjs', 'scripts/test-suites.mjs'],
    ['scripts/ci-checks.mjs', 'scripts/test-suite-catalog.mjs'],
    ['scripts/ci-checks.mjs', 'scripts/local-db.mjs'],
    ['scripts/ci-checks.mjs', '.github/workflows/checks.yml'],
    ['scripts/ci-checks.mjs', '.github/workflows/fast-checks.yml'],
    ['scripts/ci-checks.mjs', 'unknown.txt'],
    ['scripts/ci-checks.mjs', 'package.json'],
    [],
    null,
  ]) {
    assert.equal(isPlannerCoreOnly(paths), false, String(paths));
    assert.equal(scopeFor(paths).e2e, true, String(paths));
  }
  // Documentation alone is not planner-core-only and stays light.
  assert.equal(isPlannerCoreOnly(['docs/TESTING.md']), false);
  assert.deepEqual(selected(['docs/TESTING.md']), []);
  assert.equal(scopeFor(['scripts/ci-checks.mjs', 'unknown.txt']).ios_app, true);
  assert.equal(scopeFor(['scripts/ci-checks.mjs', '.github/workflows/checks.yml']).native_extension, true);
  // An advanced base or risky migration still forces everything.
  const diff = { paths: ['scripts/ci-checks.mjs'], riskyMigration: false };
  assert.equal(scopeForPullRequest(diff, true).e2e, true);
  assert.equal(scopeForPullRequest(diff, true).ios_app, true);
  assert.equal(scopeForPullRequest({ ...diff, riskyMigration: true }, false).e2e, true);
  assert.equal(scopeForPullRequest(diff, false).e2e, false);
});

test('Test merge resolution accepts an advanced stacked base, rejects wrong parents', () => {
  const base = 'a'.repeat(40);
  const advancedBase = 'b'.repeat(40);
  const head = 'c'.repeat(40);
  const descends = (ancestor, descendant) => ancestor === base && descendant === advancedBase;
  // Ordinary PR against main: parents match the event payload exactly.
  assert.deepEqual(
    resolveTestMerge({ parents: `${base} ${head}`, ciBaseSha: base, ciHeadSha: head, isAncestor: descends }),
    { baseSha: base, baseAdvanced: false });
  // Stacked PR: the base PR branch advanced between the event and
  // checkout, so the test merge parent is a descendant of the
  // payload base. The actual base is tested and flagged advanced.
  assert.deepEqual(
    resolveTestMerge({ parents: `${advancedBase} ${head}`, ciBaseSha: base, ciHeadSha: head, isAncestor: descends }),
    { baseSha: advancedBase, baseAdvanced: true });
  // Base retargeted after the upper PR merged: the new event payload
  // carries the new base, and an advance past it resolves the same way.
  assert.deepEqual(
    resolveTestMerge({ parents: `${advancedBase} ${head}`, ciBaseSha: advancedBase, ciHeadSha: head, isAncestor: descends }),
    { baseSha: advancedBase, baseAdvanced: false });
  // Wrong head parent is never accepted.
  assert.throws(
    () => resolveTestMerge({ parents: `${base} ${'d'.repeat(40)}`, ciBaseSha: base, ciHeadSha: head, isAncestor: descends }),
    /test merge parents/);
  // A base parent that does not descend from the payload base
  // (rewritten or unrelated base) is rejected, not silently tested.
  assert.throws(
    () => resolveTestMerge({ parents: `${'e'.repeat(40)} ${head}`, ciBaseSha: base, ciHeadSha: head, isAncestor: descends }),
    /test merge parents/);
  // Non-merge checkouts and octopus merges are rejected.
  assert.throws(
    () => resolveTestMerge({ parents: head, ciBaseSha: base, ciHeadSha: head, isAncestor: descends }),
    /test merge parents/);
  assert.throws(
    () => resolveTestMerge({ parents: `${base} ${head} ${advancedBase}`, ciBaseSha: base, ciHeadSha: head, isAncestor: descends }),
    /test merge parents/);
  // The aggregate gate checks the branch against the base the
  // planner actually tested, falling back to the payload base.
  assert.equal(testedBaseSha({ base: advancedBase }, base), advancedBase);
  assert.equal(testedBaseSha({ base: '' }, base), base);
  assert.equal(testedBaseSha({}, base), base);
  assert.equal(testedBaseSha(null, base), base);
});

test('An advanced base forces Full CI except for documentation-only diffs', () => {
  const docs = { paths: ['docs/migration/phase2a/auth/rules.json', 'DEVELOPMENT.md'], riskyMigration: false };
  const light = scopeForPullRequest(docs, true);
  assert.equal(light.full, false);
  assert.equal(light.static, false);
  assert.equal(light.ios_app, false);
  assert.equal(light.database_needed, false);
  assert.equal(scopeForPullRequest(docs, false).full, false);
  // Any non-documentation path, however small, keeps the Full fallback.
  for (const paths of [
    ['backend/app/llm/service.py'],
    ['docs/rules.json', 'backend/app/llm/service.py'],
    ['docs/tool.mjs'],
    ['frontend/app.json'],
    ['unknown.txt'],
    [],
  ]) {
    assert.equal(scopeForPullRequest({ paths, riskyMigration: false }, true).full, true, paths.join(','));
  }
  // A current base keeps ordinary selective planning for code.
  assert.equal(scopeForPullRequest({ paths: ['backend/app/llm/service.py'], riskyMigration: false }, false).full, false);
  // Risky migrations and unusable diffs are Full regardless of the base.
  assert.equal(scopeForPullRequest({ ...docs, riskyMigration: true }, false).full, true);
  assert.equal(scopeForPullRequest({ ...docs, riskyMigration: true }, true).full, true);
  assert.equal(scopeForPullRequest(null, false).full, true);
  assert.equal(scopeForPullRequest(null, true).full, true);
});

test('Only plain additive DDL receives the single-cutoff upgrade plan', () => {
  for (const sql of [
    'create index if not exists test on public.items (id);',
    'ALTER TABLE app_private.items ADD COLUMN label text;\nCREATE INDEX new_index ON app_private.items (id, label);\n',
  ]) assert.equal(isAdditiveMigration(sql), true, sql);
  for (const sql of [
    '', '-- unproven content', 'create index x on public.items (id); update public.items set label = id;',
    'create unique index x on public.items (label);', 'create index x on public.items (id) where active;',
    'create index x on public.items (computed(id));', 'alter table public.items add column label text;',
    'alter table app_private.items add column label text not null;',
    "alter table app_private.items add column active boolean default false;",
    'alter table app_private.items add column owner uuid references public.profiles(id);',
    'alter table app_private.items alter column value type uuid using value::uuid;',
    'alter table public.items drop column value;', 'alter table public.items add constraint positive check (value > 0);',
    'delete from public.items;', 'grant select on public.items to anon;', 'revoke all on public.items from anon;',
    'create policy p on public.items using (true);', 'alter table public.items enable row level security;',
    'create trigger hook after insert on public.items execute function dispatch();',
    "create function f() returns int language sql as $$select 1;$$;",
  ]) assert.equal(isAdditiveMigration(sql), false, sql);
});

test('PR planning includes moved paths, widens for active DB changes, and validates the tested merge', (t) => {
  const cwd = mkdtempSync(join(tmpdir(), 'reel-ci-plan-'));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8' }).trim();
  const commit = (label) => {
    git('add', '.');
    git('commit', '-qm', label);
    return git('rev-parse', 'HEAD');
  };
  const runPlan = (base, head, tested = '', event = 'pull_request') => {
    const run = spawnSync(process.execPath, [join(import.meta.dirname, 'ci-checks.mjs'), 'plan'], {
      cwd, env: { ...process.env, GITHUB_OUTPUT: '', GITHUB_STEP_SUMMARY: '', GITHUB_EVENT_NAME: event,
        GITHUB_SHA: tested, CI_BASE_SHA: base, CI_HEAD_SHA: head }, encoding: 'utf8',
    });
    return run;
  };
  const plan = (...args) => {
    const run = runPlan(...args);
    assert.equal(run.status, 0, run.stderr);
    return Object.fromEntries(run.stdout.trim().split('\n').map((row) => row.split(/=(.*)/s)));
  };
  git('init', '-q');
  git('config', 'user.name', 'CI test');
  git('config', 'user.email', 'ci@example.invalid');
  mkdirSync(join(cwd, 'ios'));
  writeFileSync(join(cwd, 'ios/View.swift'), 'fixture');
  const ancestor = commit('ancestor');
  git('checkout', '-qb', 'base');
  writeFileSync(join(cwd, 'package-lock.json'), '{}');
  const base = commit('base advances separately');
  git('checkout', '-qb', 'pr', ancestor);
  git('mv', 'ios/View.swift', 'README.md');
  commit('move out of iOS');
  writeFileSync(join(cwd, 'README.md'), 'last commit is only documentation');
  let head = commit('docs');
  assert.equal(plan(ancestor, head).ios_app, 'true');
  assert.equal(plan(ancestor, head).full, 'false');
  assert.equal(plan(base, head).base, base);
  assert.equal(plan(base, head).full, 'true');
  // The same advanced base stays light when the whole diff is documentation:
  // the plan is derived from the current test merge, not the stale branch.
  git('checkout', '-qb', 'docs-only', ancestor);
  mkdirSync(join(cwd, 'docs/migration'), { recursive: true });
  writeFileSync(join(cwd, 'docs/migration/rules.json'), '{}');
  writeFileSync(join(cwd, 'DEVELOPMENT.md'), 'fixture');
  const docsHead = commit('documentation only');
  assert.equal(plan(base, docsHead).full, 'false');
  assert.equal(plan(base, docsHead).static, 'false');
  assert.equal(plan(base, docsHead).ios_app, 'false');
  assert.equal(plan(base, docsHead).database_needed, 'false');
  git('checkout', '-q', 'pr');
  assert.equal(plan('a'.repeat(40), head).full, 'true');
  assert.equal(plan('not-a-sha', head).full, 'true');
  assert.equal(plan(head, head).full, 'true');
  for (const event of ['push', 'merge_group', 'workflow_dispatch', 'schedule']) {
    const eventPlan = plan(ancestor, head, '', event);
    assert.equal(eventPlan.full, 'true', event);
    assert.equal(eventPlan.ios_app, 'true', event);
    assert.equal(eventPlan.native_extension, 'true', event);
  }
  const directory = join(cwd, 'infrastructure/supabase/migrations');
  mkdirSync(directory, { recursive: true });
  const migration = join(directory, '0001_fix.sql');
  writeFileSync(migration, 'create index fixture on public.items (id);');
  head = commit('new plain SQL');
  assert.equal(plan(ancestor, head).full, 'false');
  assert.equal(plan(ancestor, head).upgrade_needed, 'true');
  writeFileSync(migration, 'create index changed on public.items (id);');
  const modified = commit('modify previously committed SQL');
  assert.equal(plan(head, modified).full, 'true');
  git('rm', 'infrastructure/supabase/migrations/0001_fix.sql');
  assert.equal(plan(modified, commit('delete previously committed SQL')).full, 'true');
  mkdirSync(directory, { recursive: true });
  writeFileSync(join(directory, '0002_fix.sql'), 'create policy test on fixture using (false);');
  head = commit('security SQL with a neutral filename');
  assert.equal(plan(ancestor, head).full, 'true');
  git('checkout', 'base');
  git('merge', '--no-ff', '-qm', 'test merge', head);
  const merged = git('rev-parse', 'HEAD');
  assert.equal(plan(base, head, merged).full, 'true');
  assert.match(runPlan(base, head, head).stderr, /workflow event SHA/);
  assert.match(runPlan(base, ancestor, merged).stderr, /merge parents/);
  git('checkout', '-qb', 'rename', ancestor);
  mkdirSync(join(cwd, 'frontend/src/features/socialing'), { recursive: true });
  writeFileSync(join(cwd, 'frontend/src/features/socialing/MatchForm.tsx'), 'fixture');
  const renameBase = commit('frontend fixture');
  mkdirSync(join(cwd, 'backend/app/llm'), { recursive: true });
  git('mv', 'frontend/src/features/socialing/MatchForm.tsx', 'backend/app/llm/service.py');
  const renamed = plan(renameBase, commit('move frontend code to Python'));
  assert.equal(renamed.full, 'false');
  assert.equal(renamed.e2e, 'true');
  assert.equal(renamed.ai_gateway, 'true');
});

test('CI results reject an incomplete required job and accept explicitly planned skips', () => {
  const expected = { plan: true, database: true, upgrade: false };
  const results = { plan: { result: 'success' }, database: { result: 'success' }, upgrade: { result: 'skipped' } };
  assert.equal(plannedJobsPassed(results, expected), true);
  assert.equal(plannedJobsPassed(results, { ...expected, upgrade: 'false' }), false);
  assert.equal(plannedJobsPassed(results, { plan: true, database: true }), false);
  assert.equal(plannedJobsPassed({}, {}), false);
  for (const job of ['plan', 'database']) {
    for (const result of ['failure', 'cancelled', 'skipped', undefined]) {
      assert.equal(plannedJobsPassed({ ...results, [job]: { result } }, expected), false);
    }
    const missing = { ...results };
    delete missing[job];
    assert.equal(plannedJobsPassed(missing, expected), false);
  }
  for (const result of ['success', 'failure', 'cancelled', undefined]) {
    assert.equal(plannedJobsPassed({ ...results, upgrade: { result } }, expected), false);
  }
  const outputs = Object.fromEntries(Object.entries({ ...scopeFor(['README.md']), base: 'a'.repeat(40) })
    .filter(([key]) => !key.startsWith('ios_'))
    .map(([key, value]) => [key, typeof value === 'string' ? value : JSON.stringify(value)]));
  const gateResults = {
    'db-plan': { result: 'success' },
    'database-integration-shards': { result: 'skipped' },
    'database-upgrade-shards': { result: 'skipped' },
  };
  const runGate = (plan, gateResultsOverride = gateResults) => spawnSync(
    process.execPath,
    ['scripts/ci-checks.mjs', 'result'],
    {
      env: {
        ...process.env,
        CI_BASE_REF: '',
        CI_BASE_SHA: '',
        CI_GATE: 'database',
        CI_PLAN: JSON.stringify(plan),
        CI_RESULTS: JSON.stringify(gateResultsOverride),
      },
      encoding: 'utf8',
    },
  );
  assert.equal(runGate(outputs).status, 0);
  const outcome = runGate(outputs, { ...gateResults, 'db-plan': { result: 'cancelled' } });
  assert.equal(outcome.status, 1);
  assert.match(outcome.stderr, /"db-plan":"cancelled"/);
  assert.equal(runGate({}).status, 1);
  assert.equal(runGate({ ...outputs, database_needed: 'True' }).status, 1);
});

test('Planner output contract rejects missing, malformed and inconsistent outputs', () => {
  const outputsFor = (paths) => Object.fromEntries(Object.entries({ ...scopeFor(paths), base: 'a'.repeat(40) })
    .filter(([key]) => !key.startsWith('ios_'))
    .map(([key, value]) => [key, typeof value === 'string' ? value : JSON.stringify(value)]));
  const docs = outputsFor(['README.md']);
  assert.equal(Object.hasOwn(docs, 'ios_app'), false);
  assert.equal(validatePlanOutputs(docs, 'app'), docs);
  assert.deepEqual(expectedJobsForGate('database', docs), {
    'db-plan': true,
    'database-integration-shards': false,
    'database-upgrade-shards': false,
  });
  assert.deepEqual(expectedJobsForGate('app', docs), {
    'db-plan': true,
    quality: true,
    database: true,
    'ai-gateway': false,
    'native-extension': false,
    e2e: false,
  });
  // Push/tag/dispatch plans have no PR base, and GitHub omits the empty
  // base job output from needs.db-plan.outputs.
  const push = outputsFor(null);
  delete push.base;
  assert.equal(validatePlanOutputs(push, 'app').base, '');
  assert.deepEqual(expectedJobsForGate('database', push), {
    'db-plan': true,
    'database-integration-shards': true,
    'database-upgrade-shards': true,
  });
  const ios = { ios_app: 'true', ios_ui: 'true', ios_release: 'false' };
  assert.deepEqual(expectedJobsForGate('ios', ios), { 'ios-plan': true, 'ios-build': true });
  assert.deepEqual(expectedJobsForGate('ios', { ios_app: 'false', ios_ui: 'false', ios_release: 'false' }),
    { 'ios-plan': true, 'ios-build': false });
  // `full` constrains the App checks only; native-extension is independent.
  const appFullNoNative = outputsFor(['scripts/test-suites.mjs']);
  assert.equal(appFullNoNative.full, 'true');
  assert.equal(appFullNoNative.native_extension, 'false');
  assert.equal(validatePlanOutputs(appFullNoNative, 'app'), appFullNoNative);
  assert.deepEqual(expectedJobsForGate('app', appFullNoNative), {
    'db-plan': true,
    quality: true,
    database: true,
    'ai-gateway': true,
    'native-extension': false,
    e2e: true,
  });
  assert.throws(() => validatePlanOutputs({ ...appFullNoNative, web_security: 'false' }, 'app'), /every App check/);
  assert.throws(() => validatePlanOutputs({ ...appFullNoNative, database_needed: 'false' }, 'app'), /every App check/);
  // A full plan may never quietly drop browser E2E; the planner-core-only
  // selection is expressed as full=false with individual checks instead.
  assert.throws(() => validatePlanOutputs({ ...appFullNoNative, e2e: 'false' }, 'app'), /every App check/);
  const plannerOnly = outputsFor(['scripts/ci-checks.mjs', 'docs/TESTING.md']);
  assert.equal(plannerOnly.full, 'false');
  assert.equal(plannerOnly.e2e, 'false');
  assert.equal(plannerOnly.web_security, 'true');
  assert.equal(validatePlanOutputs(plannerOnly, 'app'), plannerOnly);
  // The aggregate gate still requires the e2e job, because pilot web
  // security runs inside it; only the browser step is a planned skip.
  assert.deepEqual(expectedJobsForGate('app', plannerOnly), {
    'db-plan': true,
    quality: true,
    database: true,
    'ai-gateway': true,
    'native-extension': false,
    e2e: true,
  });
  assert.deepEqual(expectedJobsForGate('database', plannerOnly), {
    'db-plan': true,
    'database-integration-shards': true,
    'database-upgrade-shards': true,
  });
  const plannerResults = {
    'db-plan': { result: 'success' }, quality: { result: 'success' },
    database: { result: 'success' }, 'ai-gateway': { result: 'success' },
    'native-extension': { result: 'skipped' }, e2e: { result: 'success' },
  };
  assert.equal(plannedJobsPassed(plannerResults, expectedJobsForGate('app', plannerOnly)), true);
  assert.equal(plannedJobsPassed(
    { ...plannerResults, e2e: { result: 'skipped' } },
    expectedJobsForGate('app', plannerOnly),
  ), false);
  for (const invalid of [
    {},
    { ...docs, static: undefined },
    Object.fromEntries(Object.entries(docs).filter(([key]) => key !== 'static')),
    { ...docs, static: 'True' },
    { ...docs, extra: 'true' },
    { ...docs, base: 'main' },
    { ...docs, database: 'not-json' },
    { ...docs, database: '{"include":[]}' },
    { ...docs, database_needed: 'true' },
    { ...outputsFor(['unknown.txt']), e2e: 'false' },
  ]) {
    assert.throws(() => validatePlanOutputs(invalid, 'app'), /CI plan/);
  }
  assert.throws(() => validatePlanOutputs({ ios_app: 'false', ios_ui: 'true', ios_release: 'false' }, 'ios'), /without/);
  assert.throws(() => expectedJobsForGate('unknown', docs), /Unknown CI result gate/);
});

test('Result gates fail when the PR base advances during CI', async () => {
  const baseSha = 'a'.repeat(40);
  const fetchFor = (sha, ok = true, status = 200) => async (url, options) => {
    assert.match(url, /\/repos\/mindangdang\/Reel\/branches\/main$/);
    assert.equal(options.headers.authorization, 'Bearer test-token');
    return { ok, status, json: async () => ({ commit: { sha } }) };
  };
  await assertBaseCurrent({
    baseRef: 'main', baseSha, repository: 'mindangdang/Reel', token: 'test-token', fetchImpl: fetchFor(baseSha),
  });
  await assert.rejects(assertBaseCurrent({
    baseRef: 'main', baseSha, repository: 'mindangdang/Reel', token: 'test-token', fetchImpl: fetchFor('b'.repeat(40)),
  }), /advanced/);
  await assert.rejects(assertBaseCurrent({
    baseRef: 'main', baseSha, repository: 'mindangdang/Reel', token: 'test-token',
    fetchImpl: fetchFor(baseSha, false, 503),
  }), /HTTP 503/);
  await assert.rejects(assertBaseCurrent({ baseRef: 'main', baseSha }), /cannot be checked/);
  await assertBaseCurrent({});
});

test('Workflow files keep the planner and aggregate-gate contract', () => {
  const workflow = (name) => readFileSync(join(import.meta.dirname, '..', '.github/workflows', name), 'utf8');
  const checks = workflow('checks.yml');
  const ios = workflow('ios-app.yml');
  const fast = workflow('fast-checks.yml');
  const appOutputKeys = ['base', 'full', 'static', 'edge', 'audit', 'export_native', 'export_web', 'legacy',
    'ai_gateway', 'native_extension', 'e2e', 'web_security', 'database_needed', 'upgrade_needed',
    'database', 'upgrade'];
  for (const key of appOutputKeys) {
    assert.ok(checks.includes(`${key}: \${{ steps.plan.outputs.${key} }}`), `checks output ${key}`);
  }
  const dbPlanOutputs = checks.match(/  db-plan:\n(?:.*\n)*?    outputs:\n((?:      .*\n)+?)    steps:/)?.[1] ?? '';
  assert.deepEqual([...dbPlanOutputs.matchAll(/^      ([a-z0-9_]+):/gm)].map((match) => match[1]), appOutputKeys);
  for (const key of ['ios_app', 'ios_ui', 'ios_release']) {
    assert.ok(ios.includes(`${key}: \${{ steps.plan.outputs.${key} }}`), `iOS output ${key}`);
  }
  assert.match(checks, /^  app-checks:$/m);
  assert.match(ios, /^  ios-app:$/m);
  assert.match(checks, /CI_PLAN: \$\{\{ toJSON\(needs\.db-plan\.outputs\) \}\}/);
  assert.match(checks, /CI_GATE: app/);
  assert.match(checks, /CI_GATE: database/);
  assert.match(ios, /CI_PLAN: \$\{\{ toJSON\(needs\.ios-plan\.outputs\) \}\}/);
  assert.match(ios, /CI_GATE: ios/);
  assert.doesNotMatch(checks + ios, /CI_EXPECTED/);
  for (const text of [checks, ios]) {
    assert.match(text, /merge_group:/);
    assert.match(text, /tags: \['v\*'\]/);
    assert.match(text, /CI_BASE_REF: \$\{\{ github\.event\.pull_request\.base\.ref \}\}/);
    assert.match(text, /GITHUB_TOKEN: \$\{\{ github\.token \}\}/);
    assert.match(text, /node --test scripts\/ci-checks\.test\.mjs/);
    assert.doesNotMatch(text, /continue-on-error/);
  }
  assert.match(fast, /concurrency:/);
  assert.match(fast, /cancel-in-progress: true/);
  // Browser E2E and pilot web security are separate plan outputs: the e2e
  // job runs when either is selected, but each step follows its own output,
  // so a planner-core-only plan (e2e=false, web_security=true) runs web
  // security without the browser journeys.
  assert.ok(checks.includes(
    "if: ${{ needs.db-plan.outputs.e2e == 'true' || needs.db-plan.outputs.web_security == 'true' }}",
  ), 'e2e job runs for browser E2E or web security');
  assert.match(checks, /- name: Browser end-to-end\n        if: \$\{\{ needs\.db-plan\.outputs\.e2e == 'true' \}\}/);
  assert.match(checks, /- name: Pilot web security\n        if: \$\{\{ !cancelled\(\) && needs\.db-plan\.outputs\.web_security == 'true' \}\}/);
});

test('Suite diagnostics retain structured codes and never copy credential or fixture values', () => {
  assert.equal(failureDetails({
    stderr: 'SQLSTATE: 23505\npassword=bogus-fixture\nJWT=fake-fixture-jwt',
    message: 'abnormally terminated with private user content',
    status: 2,
  }), 'SQLSTATE 23505, exit/system code 2');
  assert.equal(failureDetails({ stderr: 'token=an-example api_key=another-example' }), '');
  assert.equal(failureDetails(new Error('Supabase migration failed', {
    cause: { stdout: 'SQLSTATE: 42703\nprivate_value=example', status: 1 },
  })), 'SQLSTATE 42703, exit/system code 1');
});

test('Formation upgrade chain covers every direct upgrade command', () => {
  // A future upgrade-* command added to local.sh but not to the
  // upgrade-formation-all chain (or the workflow) would silently not
  // run in CI, recreating the PR #108 coverage gap.
  const localSh = readFileSync(
    join(import.meta.dirname, '..', 'infrastructure/foundation/local.sh'), 'utf8');
  const commands = [...localSh.matchAll(/^ {2}(upgrade-[a-z0-9-]+)\)/gm)].map((m) => m[1]);
  const chain = localSh.match(/for step in ([^;]+); do/)?.[1].trim().split(/\s+/) ?? [];
  // Run individually by the Backend foundation workflow steps.
  const individual = ['upgrade-r1a', 'upgrade-r1b', 'upgrade-r2-foundation'];
  assert.deepEqual(
    commands.filter((name) => name !== 'upgrade-formation-all').sort(),
    [...individual, ...chain].sort());
  const workflow = readFileSync(
    join(import.meta.dirname, '..', '.github/workflows/backend-foundation.yml'), 'utf8');
  // Documentation under foundation/ must not trigger the full suite,
  // while any non-Markdown foundation file (or the workflow itself)
  // still does. Negations must follow the positive pattern.
  const trigger = workflow.match(/^on:\n([\s\S]*?)^permissions:/m)?.[1] ?? '';
  const patterns = [...trigger.matchAll(/^\s+- '([^']+)'$/gm)].map((m) => m[1]);
  assert.deepEqual(patterns, [
    'infrastructure/foundation/**',
    '!infrastructure/foundation/**/*.md',
    '!infrastructure/foundation/**/*.markdown',
    '.github/workflows/backend-foundation.yml',
  ]);
  for (const name of [...individual, 'upgrade-formation-all']) {
    assert.ok(workflow.includes(`local.sh ${name}`), `workflow runs ${name}`);
  }
  // Keep the required check downstream of all five early full runs.
  const [early, formation] = workflow.split('\n  foundation:\n');
  assert.match(early, /^  foundation-early:$/m);
  assert.match(formation, /^    needs: foundation-early$/m);
  const commandsIn = (job) => [...job.matchAll(/^\s*(?:run: )?bash infrastructure\/foundation\/local\.sh (\S+)$/gm)]
    .map((match) => match[1]);
  assert.deepEqual(commandsIn(early), [
    'reset', 'test', 'upgrade', 'test', 'upgrade-r1a', 'test', 'upgrade-r1b', 'test',
    'upgrade-r2-foundation', 'test', 'stop',
  ]);
  assert.deepEqual(commandsIn(formation), ['upgrade-formation-all']);
  assert.match(formation, /- \*start-baseline[\s\S]*- \*stop-baseline/);
  const iosWorkflow = readFileSync(
    join(import.meta.dirname, '..', '.github/workflows/ios-app.yml'), 'utf8');
  assert.ok(iosWorkflow.includes('node scripts/check-release-isolation.mjs'),
    'iOS workflow runs the Release isolation checker');
});
