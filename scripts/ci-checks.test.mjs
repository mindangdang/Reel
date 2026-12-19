import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fastPlan, isAdditiveMigration, plannedJobsPassed, runCommands, scopeFor } from './ci-checks.mjs';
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
    ['ios/Reel/Style.swift', ['ios_app', 'ios_ui'], ['full', 'static', 'ios_release', 'database_needed']],
    ['ios/Reel/Shared/Navigation.swift', ['ios_app', 'ios_ui', 'ios_release'], ['full', 'native_extension']],
    ['ios/Reel/Assets.xcassets/ReelLogo.imageset/logo.png', ['ios_app', 'ios_ui'], ['full', 'ios_release']],
    ['ios/ReelTests/OnboardingModelTests.swift', ['ios_app'], ['full', 'static', 'ios_ui', 'ios_release']],
    ['ios/docs/screenshots/example.jpg', [], ['static', 'ios_app']],
    ['ios/Reel/Onboarding/FaceStepView.swift', ['ios_app', 'ios_ui', 'ios_release'], ['full', 'native_extension']],
    ['frontend/plugins/reel-communication-notifications/ios/AvatarReference.swift', ['native_extension', 'database_needed'], ['full', 'ios_app']],
    ...['infrastructure/supabase/migrations/202612190175_fix_rls.sql',
      'backend/app/core/settings.py', 'backend/Dockerfile', 'ios/Reel/Shared/Gateway.swift',
      'infrastructure/supabase/functions/memory-photos/jpeg.ts', 'infrastructure/supabase/functions/_shared/http.ts',
      'frontend/src/features/ai/config.ts', 'frontend/src/features/example/route-contract.ts',
      'frontend/src/features/example/connections-api.ts', 'frontend/src/features/example/api.ts', 'frontend/src/lib/pilot-payment.ts',
      'package-lock.json', 'scripts/test-suites.mjs', '.github/workflows/checks.yml', 'unknown.txt']
      .map((path) => [path, ['full', 'audit', 'database_needed', 'upgrade_needed', 'ios_release'], []]),
  ];
  for (const [path, enabled, disabled] of scenarios) {
    const scope = scopeFor([path]);
    for (const key of enabled) assert.equal(scope[key], true, path + ' enables ' + key);
    for (const key of disabled) assert.equal(scope[key], false, path + ' skips ' + key);
  }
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
  const runPlan = (base, head, tested = '') => {
    const run = spawnSync(process.execPath, [join(import.meta.dirname, 'ci-checks.mjs'), 'plan'], {
      cwd, env: { ...process.env, GITHUB_OUTPUT: '', GITHUB_STEP_SUMMARY: '', GITHUB_EVENT_NAME: 'pull_request',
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
  assert.equal(plan('a'.repeat(40), head).full, 'true');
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
  const outcome = spawnSync(process.execPath, ['scripts/ci-checks.mjs', 'result'], {
    env: { ...process.env, CI_EXPECTED: JSON.stringify(expected),
      CI_RESULTS: JSON.stringify({ ...results, plan: { result: 'cancelled' } }) },
    encoding: 'utf8',
  });
  assert.equal(outcome.status, 1);
  assert.match(outcome.stderr, /"plan":"cancelled"/);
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
