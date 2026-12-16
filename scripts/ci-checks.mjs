import { execFileSync, spawnSync } from 'node:child_process';
import { appendFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { databaseMatrices, selectNames } from './test-suite-catalog.mjs';
import { appendSummary, checkoutSha, reproduction } from './test-suite-report.mjs';

const localCommands = {
  static: ['lint', 'typecheck', 'test:structure', 'test:quality'].map((script) => ['npm', 'run', script]),
  'web-security': [['npm', 'run', 'test:security:web']],
  'ai-gateway': [
    ['uv', 'run', '--locked', '--project', 'backend', 'ruff', 'check', 'backend'],
    ['uv', 'run', '--locked', '--project', 'backend', 'ruff', 'format', '--check', 'backend'],
    ['npm', 'run', 'test:ai-gateway'],
  ],
  legacy: [['npm', 'run', 'test:legacy']],
};

export function fastPlan(kind, text = '') {
  const targets = text.trim().split(/[\s,]+/).filter(Boolean);
  if (['database', 'upgrade', 'e2e'].includes(kind)) {
    const names = selectNames(kind, targets, { requireTargets: true });
    return { names, commands: [reproduction(kind, names)] };
  }
  if (!Object.hasOwn(localCommands, kind)) throw new Error('Unknown Fast CI category.');
  if (targets.length) throw new Error('This category does not accept targets.');
  return { names: [], commands: localCommands[kind] };
}

const required = ['db-plan', 'database-integration-shards', 'database-upgrade-shards'];

export function requiredDatabasePassed(needs) {
  return needs != null && Object.keys(needs).length === required.length
    && required.every((job) => needs[job]?.result === 'success');
}

const markdownCode = (value) => '`' + value + '`';

export function runCommands(commands, { execute = spawnSync, output = console.log, env = process.env, summary = appendSummary } = {}) {
  for (const [program, ...args] of commands) {
    const command = [program, ...args].join(' ');
    output('Run: ' + command);
    const start = performance.now();
    const { status, error, signal } = execute(program, args, { env, stdio: 'inherit', shell: false });
    const exit = status ?? 1;
    const result = `${exit === 0 ? 'PASS' : 'FAIL'} ${command} · ${((performance.now() - start) / 1000).toFixed(2)}s`;
    output(result);
    summary(['', '- ' + result]);
    if (error || signal || exit !== 0) return exit || 1;
  }
  return 0;
}

function fast(action) {
  const kind = process.env.FAST_CHECK_SUITE;
  const { names, commands } = fastPlan(kind, process.env.FAST_CHECK_TARGETS);
  if (action === 'validate') {
    const sha = checkoutSha();
    appendSummary([
      '### Fast checks · selected scope only', '',
      'Checkout ' + markdownCode(sha) + ' · category ' + markdownCode(kind), '',
      'Targets: ' + (names.length ? names.join(', ') : 'category checks'), '',
      ...commands.map((command) => '- ' + markdownCode(command.join(' '))), '',
      'Other categories and unselected suites are outside this run. Full CI is required for merge.', '',
    ]);
    console.log(`Validated ${kind}${names.length ? ' · ' + names.join(', ') : ''} at ${sha}`);
    return;
  }

  const env = { ...process.env };
  if (kind === 'static') {
    env.QUALITY_BASELINE_BASE_SHA = execFileSync('git', ['merge-base', 'HEAD', 'refs/remotes/origin/main'], { encoding: 'utf8' }).trim();
  }
  process.exitCode = runCommands(commands, { env });
  if (process.exitCode) {
    const retry = 'gh workflow run fast-checks.yml --ref BRANCH -f suite=' + kind
      + (names.length ? ' -f targets=' + names.join(',') : '');
    appendSummary([
      '', 'Reproduce: ' + commands.map((command) => markdownCode(command.join(' '))).join(' → '),
      '', 'Remote retry: ' + markdownCode(retry) + ' (verify checkout SHA)',
    ]);
  }
}

function main() {
  switch (process.argv[2]) {
    case 'matrix': {
      for (const [kind, matrix] of Object.entries(databaseMatrices())) {
        const record = `${kind}=${JSON.stringify(matrix)}\n`;
        if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, record);
        else process.stdout.write(record);
      }
      break;
    }
    case 'database-result': {
      const needs = JSON.parse(process.env.DATABASE_JOB_RESULTS ?? '{}');
      if (!requiredDatabasePassed(needs)) {
        const statuses = required.map((name) => `${name}: ${needs?.[name]?.result ?? 'missing'}`);
        appendSummary(['### Required database checks failed', '', ...statuses]);
        throw new Error('Required database checks failed: ' + statuses.join(', '));
      }
      appendSummary(['### Required database checks passed', '', 'All integration and historical upgrade shards passed.']);
      break;
    }
    case 'validate':
    case 'run':
      fast(process.argv[2]);
      break;
    default:
      throw new Error('Choose matrix, database-result, validate or run.');
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    main();
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
