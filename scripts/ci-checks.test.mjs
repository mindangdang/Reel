import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { test } from 'node:test';
import { fastPlan, requiredDatabasePassed, runCommands } from './ci-checks.mjs';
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
  for (const kind of ['static', 'web-security', 'legacy', 'ai-gateway']) {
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

test('Required Database fails closed for all incomplete matrix results', () => {
  const jobs = ['db-plan', 'database-integration-shards', 'database-upgrade-shards'];
  const success = Object.fromEntries(jobs.map((job) => [job, { result: 'success' }]));
  assert.equal(requiredDatabasePassed(success), true);
  for (const job of jobs) {
    for (const result of ['failure', 'cancelled', 'skipped', undefined]) {
      assert.equal(requiredDatabasePassed({ ...success, [job]: { result } }), false);
    }
    const missing = { ...success };
    delete missing[job];
    assert.equal(requiredDatabasePassed(missing), false);
  }
  const outcome = spawnSync(process.execPath, ['scripts/ci-checks.mjs', 'database-result'], {
    env: { ...process.env, GITHUB_STEP_SUMMARY: '', DATABASE_JOB_RESULTS: JSON.stringify({ ...success, 'db-plan': { result: 'skipped' } }) },
    encoding: 'utf8',
  });
  assert.equal(outcome.status, 1);
  assert.match(outcome.stderr, /db-plan: skipped/);
});

test('Suite diagnostics retain structured codes and never copy credential or fixture values', () => {
  assert.equal(failureDetails({
    stderr: 'SQLSTATE: 23505\npassword=bogus-fixture\nJWT=fake-fixture-jwt',
    message: 'abnormally terminated with private user content',
    status: 2,
  }), 'SQLSTATE 23505, exit/system code 2');
  assert.equal(failureDetails({ stderr: 'token=an-example api_key=another-example' }), '');
});
