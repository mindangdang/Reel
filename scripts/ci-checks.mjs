import { execFileSync, spawnSync } from 'node:child_process';
import { appendFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { availableNames, databaseMatrices, selectNames } from './test-suite-catalog.mjs';
import { appendSummary, checkoutSha, reproduction } from './test-suite-report.mjs';

const localCommands = {
  docs: [['npm', 'run', 'test:structure'], ['node', 'scripts/check-legacy.mjs']],
  static: [
    ...['lint', 'typecheck', 'test:quality', 'test:structure', 'test', 'test:design'].map((script) => ['npm', 'run', script]),
    ['node', 'scripts/check-legacy.mjs'],
  ],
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

const fullChecks = ['static', 'edge', 'audit', 'export_native', 'export_web', 'legacy',
  'ai_gateway', 'native_extension', 'e2e', 'web_security', 'ios_app', 'ios_ui', 'ios_release'];
const highRisk = /auth|payment|deposit|credit|privacy|private|session|identity|role|policy|privilege|bypass|billing|refund|ledger|encrypt|access|secret|permission|security|webhook|rls|grant|consent|verification|wallet|retention|pass|onboarding/i;

export function scopeFor(paths) {
  const checks = new Set();
  const database = new Set();
  let upgrade = false;
  let full = !paths?.length;
  for (const path of paths ?? []) {
    if (/^(?:docs\/|(?:frontend\/|ios\/|backend\/)?README\.md$|LICENSE$)/.test(path) && /\.(?:md|png|svg)$|^LICENSE$/.test(path)) continue;
    checks.add('static');
    if (/^(?:\.github\/|scripts\/|\.env|frontend\/src\/(?:infrastructure|lib)\/|package(?:-lock)?\.json$)/.test(path)
      || /\/api\.ts$|\/[^/]*contracts?\.ts$|\/types\/|\/database\.types\.|\/supabase\/rpc\.ts$|\/(?:package(?:-lock)?\.json|uv\.lock|pyproject\.toml)$/.test(path)) {
      full = true;
    } else if (path.startsWith('ios/')) {
      checks.add('ios_app');
      if (/ReelUITests|Onboarding|ReelApp|\.xcstrings|\.plist|\.xcodeproj/.test(path)) checks.add('ios_ui');
      if (highRisk.test(path) || /\.plist|\.xcodeproj/.test(path)) checks.add('ios_release');
    } else if (highRisk.test(path)) {
      full = true;
    } else if (path.startsWith('backend/')) {
      checks.add('ai_gateway');
      // Browser tests use the local AI fallback. Shared gateway API changes
      // also validate consumers and the browser bundle.
      if (/\/api|\/schemas?|\/main\.py/.test(path)) full = true;
    } else if (path.startsWith('infrastructure/supabase/migrations/')) {
      upgrade = true;
      for (const name of availableNames('database')) database.add(name);
      checks.add('e2e');
      checks.add('legacy');
    } else if (path.startsWith('infrastructure/supabase/functions/')) {
      if (path.includes('/_shared/')) full = true;
      checks.add('edge');
      database.add('test-stack-isolation');
      database.add('pilot-readiness');
      database.add('release-security');
      if (/\/push-dispatch\/|\/group-moments\//.test(path)) {
        database.add('push-lifecycle');
        database.add('v16-notifications');
      }
    } else if (path.startsWith('frontend/plugins/reel-communication-notifications/')) {
      checks.add('native_extension');
      checks.add('export_native');
      database.add('push-lifecycle');
    } else if (/^frontend\/(?:src|assets)\//.test(path)) {
      if (!path.startsWith('frontend/assets/')) checks.add('e2e');
      checks.add('export_native');
      checks.add('web_security');
    } else if (/^frontend\/tests\/(?:unit|component)\//.test(path)) {
      // Covered by the Fast CI test command.
    } else if (path.startsWith('frontend/tests/e2e/')) {
      checks.add('e2e');
    } else {
      full = true;
    }
  }
  const matrices = databaseMatrices();
  return {
    ...Object.fromEntries(fullChecks.map((check) => [check, full || checks.has(check)])),
    full,
    database_needed: full || database.size > 0,
    upgrade_needed: full || upgrade,
    database: full || upgrade ? matrices.database : { include: [{ shard: 1, targets: [...database].join(' ') }] },
    upgrade: full ? matrices.upgrade : { include: [{ shard: 1, targets: availableNames('upgrade').at(-1) }] },
  };
}

export function pullRequestDiff(base, head) {
  const gitSha = /^(?:[a-f0-9]{40}|[a-f0-9]{64})$/;
  if (!gitSha.test(base) || !gitSha.test(head)) return null;
  try {
    const git = (args) => execFileSync('git', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
    const ancestor = git(['merge-base', base, head]).trim();
    // Disable rename detection so cross-area moves check both the old and new paths.
    const diff = ['diff', '--no-renames', ancestor, head];
    const paths = git([...diff, '--name-only', '-z']).split('\0').filter(Boolean);
    const migrations = 'infrastructure/supabase/migrations/';
    let riskyMigration = false;
    if (paths.some((path) => path.startsWith(migrations))) {
      const changed = git([...diff, '--name-only', '--diff-filter=DM', '--', migrations]);
      const added = git([...diff, '--unified=0', '--diff-filter=A', '--', migrations]);
      riskyMigration = Boolean(changed) || /\b(?:policy|policies|security definer|grant|revoke|row level security|auth\.|service_role|app_private\.v12_payments|credit_ledger)\b/i.test(added);
    }
    return { paths, ancestor, riskyMigration };
  } catch {
    return null;
  }
}

export function plannedJobsPassed(needs, expected) {
  return Object.entries(expected).every(([job, shouldRun]) =>
    needs?.[job]?.result === (shouldRun ? 'success' : 'skipped'));
}

function writePlan() {
  const diff = process.env.GITHUB_EVENT_NAME === 'pull_request'
    ? pullRequestDiff(process.env.CI_BASE_SHA, process.env.CI_HEAD_SHA) : null;
  const scope = scopeFor(diff?.riskyMigration ? null : diff?.paths);
  const base = diff?.ancestor ?? '';
  const outputs = { ...scope, base };
  for (const [key, value] of Object.entries(outputs)) {
    const record = key + '=' + (typeof value === 'string' ? value : JSON.stringify(value)) + '\n';
    if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, record);
    else process.stdout.write(record);
  }
  appendSummary([
    '### CI selection',
    scope.full ? 'Full checks (full event, unclassified/high-risk changes, or no usable diff).' :
      `Selective checks for ${diff.paths.length} changed paths. Unselected jobs have no matching changes.`,
    'Selected: ' + (fullChecks.filter((check) => scope[check]).join(', ') || 'documentation and structure')
      + (scope.database_needed ? ', database' : '') + (scope.upgrade_needed ? ', upgrade' : ''),
  ]);
}

function verifyResult() {
  const needs = JSON.parse(process.env.CI_RESULTS ?? '{}');
  const expected = JSON.parse(process.env.CI_EXPECTED ?? '{}');
  if (!Object.keys(expected).length || !plannedJobsPassed(needs, expected)) {
    throw new Error('CI result differs from the plan: ' + JSON.stringify(
      Object.fromEntries(Object.keys(expected).map((job) => [job, needs[job]?.result ?? 'missing']))));
  }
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
      'Other categories and unselected suites are outside this run. Use the pull request checks for merge status.', '',
    ]);
    console.log(`Validated ${kind}${names.length ? ' · ' + names.join(', ') : ''} at ${sha}`);
    return;
  }

  const env = { ...process.env };
  if (kind === 'static' && env.FAST_CHECK_MANUAL === 'true') {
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
    case 'plan':
      writePlan();
      break;
    case 'result':
      verifyResult();
      break;
    case 'validate':
    case 'run':
      fast(process.argv[2]);
      break;
    default:
      throw new Error('Choose plan, result, validate or run.');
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
