import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const metricBaseline = {
  maxFileLines: 1, maxComplexity: 1, complexityOver15: 0, complexityOver20: 0,
  any: 0, tsIgnore: 0, tsNocheck: 0, eslintDisable: 0, todo: 0, fixme: 0,
};
const baselineJson = JSON.stringify(metricBaseline);
const filename = 'scripts/quality-baseline.json';

function fixture(t, previous = baselineJson) {
  const cwd = mkdtempSync(join(tmpdir(), 'find-friend-quality-'));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  mkdirSync(join(cwd, 'scripts'));
  mkdirSync(join(cwd, 'frontend/src'), { recursive: true });
  const source = join(cwd, 'frontend/src/example.ts');
  writeFileSync(source, 'export const answer = () => 42;\n');
  copyFileSync(new URL('./check-quality.mjs', import.meta.url), join(cwd, 'scripts/check-quality.mjs'));
  symlinkSync(fileURLToPath(new URL('../node_modules', import.meta.url)), join(cwd, 'node_modules'), 'junction');
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8' }).trim();
  git('init', '--quiet', '--template=');
  if (previous !== null) writeFileSync(join(cwd, filename), previous);
  git('add', 'frontend', 'scripts');
  git('-c', 'user.name=Quality Ratchet', '-c', 'user.email=quality@example.invalid',
    '-c', 'commit.gpgsign=false', 'commit', '--quiet', '-m', 'Base fixture');
  const sha = git('rev-parse', 'HEAD');
  writeFileSync(join(cwd, filename), baselineJson);
  return {
    sha,
    setSource(text) {
      writeFileSync(source, text);
    },
    run(baseRef, ...args) {
      const env = { ...process.env };
      delete env.QUALITY_BASELINE_BASE_SHA;
      if (baseRef !== undefined) env.QUALITY_BASELINE_BASE_SHA = baseRef;
      const result = spawnSync(process.execPath, ['scripts/check-quality.mjs', ...args], { cwd, env, encoding: 'utf8' });
      if (result.error) throw result.error;
      return result;
    },
  };
}

test('permits introducing the baseline on a valid commit with no baseline file', (t) => {
  const { run, sha } = fixture(t, null);
  const result = run(sha);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /first introduction/);
  assert.match(result.stdout, /Quality metrics:/);
});

test('fails when the base reference does not resolve to a commit', (t) => {
  const { run } = fixture(t);
  const result = run('refs/heads/missing-quality-base');
  assert.equal(result.status, 1);
  assert.match(result.stderr, /invalid Git base reference/);
  assert.doesNotMatch(result.stderr, /check skipped/);
});

test('fails when the baseline at the base commit contains malformed JSON', (t) => {
  const { run, sha } = fixture(t, '{');
  const result = run(sha);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /quality-baseline\.json at [a-f\d]+: invalid JSON/);
  assert.doesNotMatch(result.stderr, /check skipped/);
});

test('fails when the baseline at the base commit has an invalid metric', (t) => {
  const { run, sha } = fixture(t, JSON.stringify({ ...metricBaseline, maxComplexity: -1 }));
  const result = run(sha);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /missing or invalid metrics \[maxComplexity\]/);
  assert.doesNotMatch(result.stderr, /check skipped/);
});

test('fails when the working baseline raises a limit above the base commit', (t) => {
  const { run, sha } = fixture(t, JSON.stringify({ ...metricBaseline, maxFileLines: 0 }));
  const result = run(sha);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /maxFileLines raised 0 -> 1/);
});

test('permits retaining baseline limits', (t) => {
  const { run, sha } = fixture(t);
  const result = run(sha);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stderr, '');
});

test('permits lowering a baseline limit using an explicit base ref', (t) => {
  const { run } = fixture(t, JSON.stringify({ ...metricBaseline, maxComplexity: 2 }));
  const result = run(undefined, '--base', 'HEAD');
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stderr, '');
});

test('keeps checking working-tree metrics when the event supplies no base SHA', (t) => {
  const { run, setSource } = fixture(t);
  const passing = run('');
  assert.equal(passing.status, 0, passing.stderr);
  assert.match(passing.stderr, /no QUALITY_BASELINE_BASE_SHA\/--base given/);
  assert.match(passing.stdout, /Quality metrics:/);

  setSource('export const answer = (flag: boolean) => flag ? 42 : 0;\n');
  const failing = run('');
  assert.equal(failing.status, 1);
  assert.match(failing.stderr, /maxComplexity: 2 exceeds baseline 1/);
});

test('treats a new GitHub ref with an all-zero before SHA as having no base', (t) => {
  const { run } = fixture(t);
  const result = run('0'.repeat(40));
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /all-zero before SHA/);
  assert.match(result.stdout, /Quality metrics:/);
});

test('rejects an explicit --base option without a value', (t) => {
  const { run } = fixture(t);
  const result = run(undefined, '--base');
  assert.equal(result.status, 1);
  assert.match(result.stderr, /--base requires a Git commit reference/);
});
